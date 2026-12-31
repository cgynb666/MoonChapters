"""Produce a small, intentionally damaged test input with FFmpeg 9.0.1.

The muxer may now prevent this defect. A different result must not replace
the checked-in fixture. Recreate into an empty path and inspect it first.
"""
import argparse
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from verify_long import nero

TITLES = ['出发前的潮汐表', '礁石上的潮痕', '沿岸返程']
STARTS = [0, 600, 720, 1320]


def make(output):
    with TemporaryDirectory() as tmp:
        m = Path(tmp) / 'timeline.txt'
        m.write_text(';FFMETADATA1\n' + ''.join(
            f'[CHAPTER]\nTIMEBASE=1/1\nSTART={a}\nEND={b}\ntitle={title}\n'
            for a, b, title in zip(STARTS, STARTS[1:], TITLES)), encoding='utf8')
        p = Path(tmp) / 'damaged.m4b'
        subprocess.run(['ffmpeg', '-nostdin', '-v', 'warning', '-f', 'lavfi', '-i',
                        'anullsrc=r=8000:cl=mono:d=1320', '-i', m, '-map', '0:a',
                        '-map_chapters', '1', '-c:a', 'aac', '-b:a', '32k',
                        '-movie_timescale', '4410000', '-metadata', 'title=MoonChapters: Silent field notes',
                        '-movflags', '+faststart', p], check=True)
        qt = subprocess.check_output(['ffprobe', '-v', 'error', '-select_streams', 'd',
                                     '-show_entries', 'stream=time_base,nb_frames', '-of', 'csv=p=0', p])
        if qt.strip() != b'1/4410000,1' or nero(p) != [(t*10000000, s) for t,s in zip(STARTS,TITLES)]:
            raise SystemExit('Muxer did not reproduce the expected historical chapter loss.')
        with output.open('xb') as f:
            f.write(p.read_bytes())


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('output', type=Path, help='new .m4b path, never overwritten')
    make(ap.parse_args().output)
