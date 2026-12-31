"""Reconstruct one specific FFmpeg 9.0.1 regression input from a pinned recording.

No download and no audio in the template. This is a fixture, not a generic
MP4 editor. Both byte layouts and their SHA-256 values are fixed. The only
file the browser receives for the real-world test is the damaged copy.
"""
from argparse import ArgumentParser
from base64 import b64decode
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from verify_recovery import ROOT, chapters, digest, ff, qt_count

SOURCE = '11c9e27a3f49bdbebbcf92282db91315e1b2db2b53f19be4fe7751deb82db9dc'
DAMAGED = 'bd68b68eb9d3ed32fedf3c3d683f9534330e4053d43dec66c55be7d3832333e4'
SCRIPT = Path(__file__).resolve().parent


def replay(source, target):
    if source.stat().st_size != 27105003 or digest(source) != SOURCE:
        raise ValueError('Expected the exact LibriVox usconstitution_1610_librivox.m4b recording.')
    b = source.read_bytes()
    parts = json.loads((SCRIPT/'sample/constitution.json').read_text('utf8'))
    def part(name):
        return b64decode(parts[name], validate=True)
    # Source mdat starts at 608898. Three original QT samples (45, 54, 35
    # bytes) split the audio into four spans. The muxer kept only sample #2
    # and placed it before the audio. The audio stsz box is identical.
    spans = [
        part('header'), b[16043941:16043995], b[608898:615538],
        b[615583:16043941], b[16043995:18616641], b[18616676:],
        part('before_audio_stsz'), b[508:581792], part('after_audio_stsz'),
    ]
    with target.open('xb') as out:
        out.writelines(spans)
    if digest(target) != DAMAGED:
        raise ValueError('Damaged test file differs from the recorded FFmpeg 9.0.1 output.')


def packet_digest(path):
    # Ignore handler names / metadata changed by the initial remux. The copy
    # is compared with the damaged input more strictly in verify_recovery.
    rows = subprocess.check_output([
        'ffprobe','-v','error','-select_streams','a','-show_data_hash','sha256',
        '-show_entries','stream=codec_name,time_base,extradata_hash:packet=pts,dts,duration,size,data_hash',
        '-of','compact',path]).splitlines()
    assert sum(r.startswith(b'packet|') for r in rows) == 145316
    return sha256(b'\n'.join(rows)).hexdigest()


def description(path):
    return dict(sha256=digest(path), qt_samples=qt_count(path),
                ffprobe=[[str(a),str(b),t] for a,b,t in chapters(path)])


if __name__ == '__main__':
    ap = ArgumentParser()
    ap.add_argument('recording', type=Path)
    ap.add_argument('--site', type=Path, default=ROOT/'_build/site/index.html')
    ap.add_argument('--native', action='store_true')
    ap.add_argument('--capture', type=Path, help='new output directory for local results')
    ap.add_argument('--check-muxer', action='store_true',
                    help='also require the exact output of our original FFmpeg 9.0.1 build')
    args = ap.parse_args()
    source = args.recording.resolve()
    if args.capture and args.capture.exists():
        ap.error('--capture must point to a new directory')
    with TemporaryDirectory() as tmp:
        damaged = Path(tmp)/'controlled-loss.m4b'
        replay(source,damaged)
        if args.check_muxer:
            test = Path(tmp)/'fresh.m4b'
            ff('-i',source,'-map','0:a','-c','copy','-map_chapters','0',
               '-metadata','title=Test Copy','-movie_timescale','4410000',test)
            assert digest(test) == DAMAGED, 'This FFmpeg build has different muxing behavior or metadata.'
        folder = args.capture or Path(tmp)/'test'
        cmd = [sys.executable, '-B', SCRIPT/'verify_recovery.py',
               '--site',args.site,'--capture',folder,'--damaged',damaged,'--oracle',source]
        if args.native:
            cmd.append('--native')
        subprocess.run(cmd, check=True)
        recovered = folder/'recording-copy.m4b'
        packets = packet_digest(source)
        assert packet_digest(damaged) == packets == packet_digest(recovered)
        print('All 145316 packet timestamps, sizes, hashes and codec parameters match the source.')
        # One explicit comparator, not a claim about every FFmpeg workflow.
        remux = Path(tmp)/'direct.m4b'
        ff('-i',damaged,'-map','0:a','-map_chapters','0','-c','copy','-movie_timescale','44100',remux)
        evidence = dict(ffmpeg=subprocess.check_output(['ffmpeg','-version']).splitlines()[0].decode(),
                        packet_report_sha256=packets, original=description(source),
                        damaged=description(damaged), direct_remux=description(remux),
                        recovered=description(recovered),
                        remux_matched=chapters(remux)==chapters(source))
        print('Local FFmpeg direct remux matches all original chapters:',evidence['remux_matched'])
        if args.capture:
            (folder/'comparison.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2),encoding='utf8')
