"""Read real downloads independently. The short fixture uses a high movie
clock to exercise the same wide durations on different FFmpeg releases."""
from argparse import ArgumentParser
from fractions import Fraction
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import subprocess

from mutagen import version as mutagen_version
from mutagen.mp4 import MP4
from playwright.sync_api import sync_playwright, expect

ROOT = Path(__file__).resolve().parents[1]


def ff(*args):
    subprocess.run(['ffmpeg', '-nostdin', '-v', 'error', *args], check=True)


def fixture(root):
    for name, hz, times, scale in [
        ('good', 440, [0, 1, 4, 6], 1000),
        ('wrong', 880, [0, 1, 4, 6], 1000),
        ('bad', 440, [0, 1], 1000000000),
    ]:
        text = ';FFMETADATA1\n' + ''.join(
            f'[CHAPTER]\nTIMEBASE=1/1\nSTART={a}\nEND={b}\ntitle={name}-{a}\n'
            for a, b in zip(times, times[1:]))
        m = root / 'toc.txt'
        m.write_text(text, encoding='ascii')
        ff('-f', 'lavfi', '-i', f'sine=f={hz}:r=22050:d=6', '-i', m,
           '-map', '0:a', '-map_chapters', '1', '-c:a', 'aac',
           '-movie_timescale', str(scale), '-metadata', 'title='+name,
           '-movflags', '+faststart', root / (name+'.m4b'))


def boxes(data):
    at = 0
    while at < len(data):
        n = int.from_bytes(data[at:at+4], 'big')
        assert 8 <= n <= len(data)-at
        yield data[at+4:at+8], data[at+8:at+n]
        at += n


def inspect(path):
    movie = list(boxes(dict(boxes(path.read_bytes()))[b'moov']))
    mvhd = dict(movie)[b'mvhd']
    for k, raw in movie:
        if k != b'trak':
            continue
        track = dict(boxes(raw))
        media = dict(boxes(track[b'mdia']))
        if media[b'hdlr'][8:12] != b'text':
            continue
        tk, md = track[b'tkhd'], media[b'mdhd']
        el = dict(boxes(track[b'edts']))[b'elst']
        st = dict(boxes(dict(boxes(media[b'minf']))[b'stbl']))
        def number(buf, start, length=4):
            assert len(buf) >= start+length
            return int.from_bytes(buf[start:start+length], 'big')
        def width(buf):
            assert buf[0] in (0, 1)
            return 4+4*buf[0]
        ms = number(mvhd, 4+2*width(mvhd))
        hz = number(md, 4+2*width(md))
        durations = [number(tk, 12+2*width(tk), width(tk)), number(el, 8, width(el))]
        assert durations[0] == durations[1]
        assert number(el, 4) == 1 and number(el, 8+width(el), width(el)) == 0
        assert number(el, 8+2*width(el)) == 65536
        times = st[b'stts']
        steps = []
        for i in range(number(times, 4)):
            n = number(times, 8+i*8)
            assert 0 < n <= 10
            steps.extend([number(times, 12+i*8)]*n)
        assert sum(steps) == number(md, 8+2*width(md), width(md))
        assert Fraction(sum(steps), hz) == Fraction(durations[0], ms)
        return mvhd, dict(movie_hz=ms, chapter_hz=hz, versions=[tk[0], md[0], el[0]],
                          steps=steps, movie_ticks=durations[0])
    raise AssertionError('missing chapter track')


def nero(path):
    movie = dict(boxes(path.read_bytes()))[b'moov']
    data = dict(boxes(dict(boxes(movie))[b'udta']))[b'chpl']
    assert data[0] == 1
    at, rows = 9, []
    for _ in range(data[8]):
        tick = int.from_bytes(data[at:at+8], 'big')
        end = at+9+data[at+8]
        assert end <= len(data)
        rows.append((tick, data[at+9:end].decode('utf8')))
        at = end
    assert at == len(data)
    return rows


def audio(path):
    return subprocess.check_output(['ffprobe', '-v', 'error', '-select_streams', 'a',
        '-show_packets', '-show_streams', '-show_data_hash', 'sha256', '-show_entries',
        'stream=codec_name,time_base,extradata_hash:packet=pts,dts,duration,size,data_hash',
        '-of', 'compact', path])


def chapters(path):
    rows = json.loads(subprocess.check_output(['ffprobe', '-v', 'error', '-show_chapters',
                                               '-of', 'json', path]))['chapters']
    return [(c['start']*Fraction(c['time_base']), c['end']*Fraction(c['time_base']),
             c['tags']['title']) for c in rows]


def verify(root, page, url, native=None, capture=False):
    good, bad, wrong = [root/(n+'.m4b') for n in ['good','bad','wrong']]
    old, before = inspect(bad)
    assert len(before['steps']) == 1
    page.goto(url)
    page.click('[data-mode=diff]')
    status, apply, save = [page.locator('#repair-'+s) for s in ('status','apply','save')]
    for ref in (wrong, good):
        page.click('#diff-clear')
        for i, path in enumerate((ref, bad)):
            page.set_input_files(f'[data-side="{i}"] input', path)
        page.wait_for_selector('#diff-download:enabled')
        page.select_option('#repair-basis', 'rebuild')
        page.click('#repair-preview')
        if ref == wrong:
            expect(status).to_contain_text('AAC 不一致', timeout=15000)
            expect(apply).to_be_hidden()
            expect(save).to_be_hidden()
    expect(apply).to_be_visible(timeout=30000)
    summary = page.locator('#repair-summary')
    expect(summary).to_contain_text('个 AAC 包')
    expect(summary).to_contain_text('仅调整章节时基')
    for w in [320,390,1280]:
        page.set_viewport_size({'width':w,'height':860})
        assert page.evaluate('document.documentElement.scrollWidth<=innerWidth')
        if capture and w != 320:
            summary.scroll_into_view_if_needed()
            page.evaluate("document.querySelector('#repair-summary').scrollIntoView({block:'center'})")
            page.screenshot(path=root/f'{w}.png')
    apply.click()
    expect(status).to_contain_text('校验通过',timeout=30000)
    with page.expect_download() as download:
        save.click()
    out = root/'copy.m4b'
    download.value.save_as(out)
    movie, after = inspect(out)
    assert old == movie and after['versions'][0::2] == [1,1]
    assert after['chapter_hz'] < before['chapter_hz']
    assert len(after['steps']) == 3 and all(0 < n < 2147483647 for n in after['steps'])
    rows = chapters(good)
    assert chapters(out) == rows and len(rows) == 3
    ticks = nero(out)
    assert ticks == [(int(start*10000000 + Fraction(1,2)), title) for start, _, title in rows]
    # 1.47.0 divides by the movie clock after dividing by 10,000. Keep
    # this observation separate from the exact on-disk chpl check above.
    legacy = mutagen_version == (1,47,0)
    reader = list(MP4(out).chapters)
    assert len(reader) == len(ticks)
    for c, (tick, title) in zip(reader,ticks):
        expected = tick/10000/after['movie_hz'] if legacy else tick/10000000
        assert c.title == title and abs(c.start-expected) < 1e-8
    print('Mutagen',mutagen_version,'Nero starts',[c.start for c in reader],
          'legacy movie-clock scaling' if legacy else '100 ns ticks')
    tags = MP4(bad).tags
    assert tags == MP4(out).tags and tags != MP4(good).tags
    if capture:
        assert rows[1][0] == Fraction(76,75)
        assert bytes(MP4(out)['covr'][0]) == (root/'new.jpg').read_bytes()
        assert all(tags.get(k)==[v] for k,v in [('©nam','new'),('©ART','reader'),
                                                 ('©alb','collection'),('©cmt','retained')])
    av = audio(bad)
    assert b'extradata_hash=SHA256:' in av and av.count(b'packet|') > 100
    assert av == audio(out) == audio(good) and av != audio(wrong)
    ff('-xerror','-i',out,'-map','0:a','-f','null','-')
    if native:
        dest = root/'native.m4b'
        for ref in [wrong,good]:
            proc = subprocess.run([native,'--rebuild',ref,bad,dest],capture_output=True)
            if ref == wrong:
                assert proc.returncode == 2 and not dest.exists() and b'AAC' in proc.stdout, proc.stdout
            else:
                assert proc.returncode == 0 and dest.read_bytes() == out.read_bytes(), proc.stdout
    report = dict(before=before,after=after,packets=av.count(b'packet|'),
                  starts=[str(r[0]) for r in rows], wrong_rejected=True,
                  nero_ticks=[t for t,_ in ticks],mutagen_version=mutagen_version,
                  mutagen_starts=[c.start for c in reader],
                  audio_equal=True,metadata_equal=True,decoded=True)
    print(report,flush=True)
    if capture:
        (root/'result.json').write_text(json.dumps(report,indent=2),encoding='utf8')


if __name__ == '__main__':
    parser = ArgumentParser()
    parser.add_argument('--native',action='store_true')
    parser.add_argument('--bundle',type=Path)
    args = parser.parse_args()
    binary = None
    if args.native:
        folder = ROOT/'examples/media_batch/_build/native/release/build'
        binary, = (p for p in folder.rglob('*') if p.name in ('media_batch','media_batch.exe')
                   and p.is_file())
    html = (args.bundle/'preview.html' if args.bundle else ROOT/'_build/site/index.html').resolve()
    with TemporaryDirectory() as tmp, sync_playwright() as pw:
        browser = pw.chromium.launch(channel='chrome',headless=True)
        page = browser.new_page(offline=True)
        errors = []
        page.on('pageerror',lambda e: errors.append(str(e)[:120]))
        page.on('request',lambda r: errors.append(r.url[:100]) if r.url.startswith('http') else None)
        if args.bundle:
            for n in ['600','974']:
                verify(args.bundle/n,page,html.as_uri(),binary,True)
        else:
            root = Path(tmp)
            fixture(root)
            verify(root,page,html.as_uri(),binary)
        browser.close()
        assert not errors, errors
