"""Check the standalone native consumer in an independent workspace."""
import json
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parent
subprocess.run(['moon', 'build', '--target', 'native', '--release'], cwd=root, check=True)
binaries = [p for p in (root/'_build/native/release/build').rglob('*')
            if p.name in ('media_batch', 'media_batch.exe') and p.is_file()]
assert len(binaries) == 1, list((root/'_build/native/release/build').rglob('*.exe'))

with tempfile.TemporaryDirectory() as tmp:
    def movie(title, *options):
        p = Path(tmp)/(title+' test.m4b')
        meta = p.with_suffix('.ffmeta')
        meta.write_text(';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1\nSTART=0\nEND=2\ntitle='+title+'\n', encoding='utf8')
        subprocess.run(['ffmpeg','-nostdin','-v','error','-f','lavfi','-i',
                        'anullsrc=r=48000:cl=mono:d=2','-i',meta,'-map','0:a',
                        '-map_chapters','1','-c:a','aac',*options,p],check=True)
        return p

    def compare(status, *paths):
        p = subprocess.run([binaries[0], *paths], capture_output=True)
        assert p.returncode == status, (p.returncode,p.stdout[:500],p.stderr[:500])
        assert str(tmp).encode() not in p.stdout
        return [json.loads(line) for line in p.stdout.splitlines()]

    a, b = movie('例题'), movie('习题')
    same, = compare(0,a,a)
    assert not same['report']['changed']
    change, = compare(1,a,b)
    assert change['report']['changed']
    assert len(change['report']['tables']) == 2
    for t in change['report']['tables']:
        assert t['pairs'][0]['title_differs']
    broken, good = compare(2,a,a.with_suffix('.missing'),a,b)
    assert broken['side'] == 'processed' and good['report'] == change['report']
    longer = movie('改为较长标题')
    destination = Path(tmp)/'重建副本.m4b'
    original = b.read_bytes()
    plan, = compare(0,'--preview-rebuild',longer,b)
    assert not destination.exists() and plan['preview']['changed']
    normal, = compare(1,longer,b)
    assert plan['preview']==normal['report']
    assert plan['preview']['original']['quicktime'][0]['title']=='改为较长标题'
    assert plan['preview']['processed']['quicktime'][0]['title']=='习题'
    for table in ['quicktime','nero']:
        assert plan['planned'][table][0]['title']=='改为较长标题'
    result, = compare(0,'--rebuild',longer,b,destination)
    assert result['verified'] and result['chapters']==1
    assert result['output_size']==destination.stat().st_size==plan['output_size']
    saved = destination.read_bytes()
    compare(2,'--rebuild',longer,b,destination)
    compare(2,'--rebuild',longer,b,b)
    assert destination.read_bytes()==saved and b.read_bytes()==original
    rebuilt, = compare(0,longer,destination)
    assert not rebuilt['report']['changed']
    qt = movie('单表','-movflags','+disable_chpl')
    qt_plan, = compare(0,'--preview-rebuild',longer,qt)
    assert qt_plan['preview']['sources_changed']
    assert qt_plan['preview']['original']['source']=='both'
    assert qt_plan['preview']['processed']['source']=='qt-only'
    assert qt_plan['planned']['nero'] is None
    qt_copy = Path(tmp)/'单表副本.m4b'
    compare(0,'--rebuild',longer,qt,qt_copy)
    check, = compare(1,qt,qt_copy)
    assert not check['report']['sources_changed']
    for key in ['quicktime','nero']:
        assert check['report']['processed'][key]==qt_plan['planned'][key]
    # A complete two-second reference may extend a short text track.
    short = Path(tmp)/'short.m4b'
    meta = short.with_suffix('.ffmeta')
    meta.write_text(';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\nEND=1976\ntitle=Short\n',encoding='utf8')
    subprocess.run(['ffmpeg','-nostdin','-v','error','-f','lavfi','-i',
                    'anullsrc=r=48000:cl=mono:d=2','-i',meta,'-map','0:a',
                    '-map_chapters','1','-c:a','aac',short],check=True)
    preview, = compare(0,'--preview-rebuild',a,short)
    assert preview['planned']['extended_tail'] and preview['planned']['chapter_regions']==1
    extended = Path(tmp)/'extended.m4b'
    compare(0,'--rebuild',a,short,extended)
    compare(0,a,extended)
    print('Native short track extension verified.')
    print('Native input order and QT-only output verified.')
    print('Native preview, rebuild, read-back and exclusive creation passed.')
    print('Native range I/O, UTF-8 paths, batch isolation and exit codes passed.')
