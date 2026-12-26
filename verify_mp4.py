"""Independent FFmpeg fixtures for the range reader. No private media required."""
import json
import subprocess
from fractions import Fraction
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parent
FF = ['ffmpeg', '-nostdin', '-n', '-v', 'error']


def run(*args):
    return subprocess.check_output(args)


def probe(path):
    return json.loads(run('node', ROOT / 'probe_js/read.mjs', path))[0]


def expect_file(path, duration, delta):
    result = probe(path)
    info = json.loads(run('ffprobe', '-v', 'error', '-show_chapters',
                          '-show_entries', 'stream=codec_type,duration', '-of', 'json', path))
    assert result.get('source') == 'quicktime', (path.name, result)
    assert Fraction(result['playback']) == duration, result
    for stream in info['streams']:
        if stream['codec_type'] in ('audio', 'video'):
            assert Fraction(stream['duration']) == duration, stream
    assert len(info['chapters']) == len(result['chapters']) == 2
    for ref, actual in zip(info['chapters'], result['chapters']):
        assert actual['title'] == ref['tags']['title'], (actual, ref)
        for key in ('start', 'end'):
            assert Fraction(actual[key]) == ref[key]*Fraction(ref['time_base']), (actual, ref)
    assert Fraction(result['tail_delta']) == delta, result
    print(path.name, result['chapters'][1]['start'], result['playback'],
          result['tail_delta'], result['bytes'], '/', result['size'])
    return result


def number(n, width=4):
    return n.to_bytes(width, 'big')


def make_box(kind, payload):
    return number(8+len(payload)) + kind + payload


def rewrite(data, change):
    """Rewrite only our own tiny 32-bit fixture with moov at the end."""
    out = bytearray()
    pos = 0
    while pos < len(data):
        size = int.from_bytes(data[pos:pos+4], 'big')
        kind = data[pos+4:pos+8]
        assert 8 <= size <= len(data)-pos
        body = data[pos+8:pos+size]
        if kind in (b'moov', b'trak', b'mdia', b'minf', b'stbl', b'tref', b'udta', b'edts'):
            body = rewrite(body, change)
        out += make_box(*change(kind, body))
        pos += size
    return bytes(out)


def verify(root):
    video = root / 'no-chapters.mp4'
    run(*FF, '-f', 'lavfi', '-i', 'color=s=160x90:r=25:d=15', '-c:v', 'libx264',
        '-g', '375', '-bf', '0', '-sc_threshold', '0', video)
    blank = probe(video)
    assert blank.get('source') == 'none' and blank['playback'] == '15/1', blank
    assert not blank['chapters'] and blank['tail_delta'] is None
    meta = root / 'test.ffmeta'
    for name, end, cut, flags in [('too-long', 60, 0, '+faststart'),
                                   ('short', 12, 0, '+disable_chpl'),
                                   ('trim', 9, 6, '+disable_chpl'),
                                   ('trim-long', 12, 6, '+faststart')]:
        meta.write_text(';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1\nSTART=0\nEND=5\ntitle=Intro\n'
                        f'[CHAPTER]\nTIMEBASE=1/1\nSTART=5\nEND={end}\ntitle=Part 2\n',
                        encoding='utf-8')
        target = root / (name+'.mp4')
        run(*FF, '-ss', str(cut), '-i', video, '-i', meta, '-map', '0:v', '-map_chapters',
            '1', '-c:v', 'copy', '-movflags', flags, target)
        expect_file(target, 15-cut, end-(15-cut))

    # A complete CFR permutation proves the untrimmed presentation end.
    bframes = root / 'reordered.mp4'
    meta.write_text(';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1\nSTART=0\nEND=5\ntitle=Intro\n'
                    '[CHAPTER]\nTIMEBASE=1/1\nSTART=5\nEND=15\ntitle=End\n', encoding='utf-8')
    run(*FF, '-f', 'lavfi', '-i', 'color=s=160x90:r=25:d=10',
        '-f', 'lavfi', '-i', 'anullsrc=r=48000:cl=mono:d=10', '-i', meta,
        '-map', '0:v', '-map', '1:a', '-map_chapters', '2',
        '-c:v', 'libx264', '-bf', '2', '-c:a', 'aac', bframes)
    reordered = probe(bframes)
    assert reordered.get('source') == 'quicktime', reordered
    assert Fraction(reordered['chapters'][-1]['end']) == 15, reordered
    assert reordered['playback']=='10/1' and reordered['tail_delta']=='5/1', reordered
    # Offset a run by a fraction of a frame. Chapters remain readable.
    bad = bytearray(bframes.read_bytes())
    index = bad.index(b'ctts') + 16
    bad[index+3] ^= 1
    uncertain = root / 'uncertain.mp4'
    uncertain.write_bytes(bad)
    broken = probe(uncertain)
    assert broken['chapters']==reordered['chapters']
    assert broken['playback'] is None and broken['tail_delta'] is None, broken

    audio = root / 'chapter.m4b'
    meta.write_text(';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/75\nSTART=0\nEND=76\ntitle=开场\n'
                    '[CHAPTER]\nTIMEBASE=1/75\nSTART=76\nEND=225\ntitle=例题\\#1\\=A\\;B\n',
                    encoding='utf-8')
    run(*FF, '-f', 'lavfi', '-i', 'anullsrc=r=48000:cl=mono:d=3', '-i', meta,
        '-map', '0:a', '-map_chapters', '1', '-c:a', 'aac', audio)
    result = expect_file(audio, 3, 0)
    assert result['chapters'][1]['title'] == '例题#1=A;B'
    # Some FFmpeg versions quantize chapter tracks to milliseconds.
    assert abs(Fraction(result['chapters'][1]['start']) - Fraction(76, 75)) <= Fraction(1, 2000)
    raw = audio.read_bytes()
    assert raw.index(b'mdat') < raw.index(b'moov')
    pad = 50 * 1024**2

    def widen(kind, body):
        if kind != b'stco':
            return kind, body
        return b'co64', body[:8] + b''.join(
            number(int.from_bytes(body[i:i+4], 'big') + pad, 8)
            for i in range(8, len(body), 4))

    large = root / 'co64.m4b'
    widened = rewrite(raw, widen)
    first = int.from_bytes(widened[:4], 'big')
    with large.open('wb') as f:
        f.write(widened[:first]+number(1)+b'free'+number(pad, 8))
        f.seek(first+pad)
        f.write(widened[first:])
    big = expect_file(large, 3, 0)
    assert big['bytes'] < 65536 and big['reads'] < 32, big

    def variant(name, change):
        path = root / (name+'.m4b')
        path.write_bytes(rewrite(raw, change))
        return probe(path)

    def replace(kind, fn):
        return lambda k, b: fn(b) if k == kind else (k, b)

    nero = variant('nero', replace(b'chap', lambda b: (b'free', b)))
    assert nero.get('source') == 'nero-only' and not nero['chapters'], nero
    for payload in (b'\x01'+bytes(8)+b'GARBAGE', bytes(4)+number(2)+bytes(20)):
        def malformed(kind, body):
            if kind == b'chap':
                return b'free', body
            if kind == b'chpl':
                return kind, payload
            return kind, body
        bad = variant('nero-extra', malformed)
        assert 'Nero' in bad.get('error', '') and 'source' not in bad, bad

    terminated = variant('terminated', replace(b'udta', lambda b: (b'udta', b+bytes(4))))
    assert terminated.get('chapters') == result['chapters'], terminated

    # Re-encode 32-bit times with version 1 fields. moov follows mdat.
    def version_one(kind, body):
        if kind not in (b'mvhd', b'tkhd', b'mdhd', b'elst') or body[0] != 0:
            return kind, body
        v1 = b'\x01'+body[1:4]
        if kind == b'elst':
            assert body[4:8] == number(1)
            return kind, v1+body[4:8]+bytes(4)+body[8:12]+bytes(4)+body[12:]
        pos = 20 if kind == b'tkhd' else 16
        return kind, v1+bytes(4)+body[4:8]+bytes(4)+body[8:pos]+bytes(4)+body[pos:]

    wide = variant('time64', version_one)
    for key in ('source', 'chapters', 'playback', 'tail_delta'):
        assert wide.get(key) == result[key], wide

    def subtitle(kind, body):
        if kind == b'hdlr' and body[8:12] == b'text':
            return kind, body[:8]+b'sbtl'+body[12:]
        if kind == b'stsd' and body[12:16] == b'text':
            return kind, body[:12]+b'tx3g'+body[16:]
        return kind, body

    unsupported = variant('subtitle', subtitle)
    assert 'tx3g' in unsupported.get('error', ''), unsupported
    conflict = variant('conflict', replace(b'chpl', lambda b: (b'chpl', b[:-1]+b'X')))
    assert conflict.get('source') == 'conflict' and not conflict['chapters'], conflict

    def slow_audio(b):
        # The first edit belongs to the audio track, the second to chapter text.
        nonlocal first_edit
        if first_edit:
            first_edit = False
            return b'elst', b[:-4] + number(32768)
        return b'elst', b

    first_edit = True
    uncertain = variant('rate', replace(b'elst', slow_audio))
    assert uncertain.get('source') == 'quicktime' and uncertain['playback'] is None, uncertain
    assert uncertain['tail_delta'] is None and uncertain['chapters'] == result['chapters']
    corrupt = {
        'offset': replace(b'stco', lambda b: (b'stco', b[:8]+bytes(len(b)-8))),
        'count': replace(b'stsz', lambda b: (b'stsz', b[:8]+number(2**32-1)+b[12:])),
        'chapter-edit': replace(b'elst', lambda b: (b'elst', b[:-4]+number(32768))),
        'fragment': replace(b'mdat', lambda b: (b'moof', b)),
        'sample': replace(b'mdat', lambda b: (b'mdat', bytes(len(b)))),
    }
    for name, change in corrupt.items():
        bad = variant(name, change)
        assert 'error' in bad and 'chapters' not in bad, (name, bad)
    broken = root / 'truncated.m4b'
    broken.write_bytes(raw[:-1])
    assert 'error' in probe(broken)
    print('Passed no-chapter, Nero-only, conflicting, unknown duration and rejection cases.')


if __name__ == '__main__':
    with TemporaryDirectory() as temp:
        verify(Path(temp))
