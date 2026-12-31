"""Retitle two copies of the pinned recording, without forcing a movie clock.

This opt-in experiment needs a muxer exhibiting the original issue, such as
our FFmpeg 9.0.1 build. Use replay_recording.py for the version-independent
fixture. No download or changes to the reader's original file.
"""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from mutagen import version_string
from mutagen.mp4 import MP4

from replay_recording import SOURCE, description, packet_digest
from verify_recovery import ROOT, boxes, chapters, digest, ff, headers, nero, qt_count

TITLE = 'New Title'
SCRIPT = Path(__file__).resolve().parent


def cover_digest(path):
    images = MP4(path).get('covr', [])
    if not images:
        return None
    image, = images
    return sha256(image).hexdigest()


def describe(path):
    mv = dict(boxes(dict(boxes(path.read_bytes()))[b'moov']))[b'mvhd']
    offset = 4 + 8 * (1 + mv[0])
    hz = int.from_bytes(mv[offset:offset+4], 'big')
    return dict(**description(path), movie_hz=hz, title=MP4(path).get('\xa9nam'),
                cover_sha256=cover_digest(path))


def retitle(src, dst):
    result = subprocess.run([
        'ffmpeg', '-nostdin', '-v', 'error', '-i', src, '-c', 'copy',
        '-metadata', 'title='+TITLE, dst,
    ], capture_output=True, check=True)
    assert MP4(dst)['\xa9nam'] == [TITLE]
    return dict(**describe(dst), returncode=result.returncode,
                duration_warnings=result.stderr.count(b'Application provided duration'))


def run(args, tmp):
    original = args.recording.resolve()
    if digest(original) != SOURCE:
        raise ValueError('Expected the exact LibriVox usconstitution_1610_librivox.m4b recording.')
    tagged = tmp/'with-cover.m4b'
    plain = tmp/'without-cover.m4b'
    control = tmp/'control.m4b'
    damaged = tmp/'retitled-with-cover.m4b'
    direct = tmp/'direct.m4b'
    folder = args.capture.resolve() if args.capture else tmp/'results'

    # Normalize BOTH copies with the same tag editor before changing the title.
    shutil.copyfile(original, tagged)
    shutil.copyfile(original, plain)
    MP4(tagged).save()
    media = MP4(plain)
    del media['covr']
    media.save()
    jpeg = cover_digest(original)
    assert jpeg and jpeg == cover_digest(tagged) and cover_digest(plain) is None
    assert {k:v for k,v in MP4(tagged).items() if k != 'covr'} == dict(MP4(plain))
    assert qt_count(original) == qt_count(tagged) == qt_count(plain) == 3
    assert chapters(original) == chapters(tagged) == chapters(plain)

    info = dict(
        ffmpeg=subprocess.check_output(['ffmpeg','-version']).splitlines()[0].decode(),
        mutagen=version_string, jpeg_sha256=jpeg,
        command='ffmpeg -nostdin -v error -i input.m4b -c copy -metadata "title=New Title" out.m4b',
        direct_command='ffmpeg -i damaged.m4b -c copy -movie_timescale 44100 direct.m4b',
        original=describe(original), with_cover=describe(tagged), without_cover=describe(plain),
        control=retitle(plain, control), damaged=retitle(tagged, damaged),
    )
    for key in ('control', 'damaged'):
        row = info[key]
        print(key, row['movie_hz'], 'Hz, QT samples:', row['qt_samples'],
              'duration diagnostics:', row['duration_warnings'], flush=True)
    if qt_count(damaged) != 1 or len(nero(damaged)) != 3:
        raise SystemExit('This muxer did not reproduce the expected loss. No recovery tested.')
    assert chapters(control) == chapters(original) and qt_count(control) == 3
    assert cover_digest(damaged) == jpeg and cover_digest(control) is None

    ff('-i', damaged, '-c', 'copy', '-movie_timescale', '44100', direct)
    info['direct_remux'] = describe(direct)
    info['remux_matched'] = chapters(direct) == chapters(original)
    cmd = [sys.executable, '-B', SCRIPT/'verify_recovery.py', '--site', args.site.resolve(),
           '--damaged', damaged, '--oracle', original, '--capture', folder]
    if args.native:
        cmd.append('--native')
    subprocess.run(cmd, check=True)
    restored = folder/'recording-copy.m4b'
    assert headers(damaged) == headers(restored)
    assert cover_digest(restored) == jpeg and MP4(restored)['\xa9nam'] == [TITLE]
    assert qt_count(restored) == 3 and chapters(restored) == chapters(original)
    info['recovered'] = describe(restored)
    info['packet_report_sha256'] = packet_digest(original)
    for path in (tagged, plain, control, damaged, direct, restored):
        assert packet_digest(path) == info['packet_report_sha256'], path.name
    assert digest(original) == SOURCE
    print('Title and JPEG retained. Exact chapters. All seven AAC packet reports match.')
    print('Direct remux matches all original chapters:', info['remux_matched'])
    if args.keep_input:
        shutil.copyfile(damaged, folder/damaged.name)
    if args.capture:
        (folder/'comparison.json').write_text(
            json.dumps(info, ensure_ascii=False, indent=2), encoding='utf8')


if __name__ == '__main__':
    ap = ArgumentParser()
    ap.add_argument('recording', type=Path)
    ap.add_argument('--site', type=Path, default=ROOT/'_build/site/index.html')
    ap.add_argument('--native', action='store_true')
    ap.add_argument('--capture', type=Path, help='new directory for results')
    ap.add_argument('--keep-input', action='store_true', help='also save the damaged copy')
    options = ap.parse_args()
    if options.keep_input and not options.capture:
        ap.error('use --capture with --keep-input')
    if options.capture and options.capture.exists():
        ap.error('choose a new capture directory')
    with TemporaryDirectory() as directory:
        run(options, Path(directory))
