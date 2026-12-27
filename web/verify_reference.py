"""Ordinary-clock reference checks against real, same-duration AAC encodes."""
from argparse import ArgumentParser
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import subprocess

from playwright.sync_api import sync_playwright, expect
from verify_long import ROOT, ff, audio, chapters


def fixtures(root):
    for name, tone, title, clock in [
        ('target',440,'Draft',1000), ('same',440,'Final',1000),
        ('wrong',880,'False',1000), ('other-clock',440,'Final',22050),
    ]:
        meta = root/'outline.ffmeta'
        meta.write_text(';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1\nSTART=0\nEND=4\n'
                        f'title={title}\n', encoding='utf8')
        ff('-f','lavfi','-i',f'sine=f={tone}:r=22050:d=4','-i',meta,
           '-map','0:a','-map_chapters','1','-c:a','aac','-movie_timescale',
           str(clock),root/(name+'.m4b'))
    raw = (root/'same.m4b').read_bytes()
    muted = bytearray(raw)
    at = muted.index(b'tkhd')+4+36
    assert muted[at:at+2] == bytes([1,0])
    muted[at:at+2] = bytes(2)
    (root/'muted.m4b').write_bytes(muted)
    # Sound entry v1 is outside AacVerifier's accepted set.
    unknown = bytearray(raw)
    at = unknown.index(b'mp4a')+4+8
    assert unknown[at:at+2] == bytes(2)
    unknown[at:at+2] = bytes([0,1])
    (root/'unsupported.m4b').write_bytes(unknown)
    (root/'renamed.mp4').write_bytes((root/'wrong.m4b').read_bytes())
    assert audio(root/'target.m4b') == audio(root/'same.m4b') != audio(root/'wrong.m4b')


def native_test(binary, root):
    dst = root/'native.m4b'
    def run(ref, write):
        args = ['--rebuild' if write else '--preview-rebuild', root/ref,root/'target.m4b']
        if write:
            args.append(dst)
        return subprocess.run([binary,*args], capture_output=True)
    for ref in ['wrong.m4b','muted.m4b','unsupported.m4b','renamed.mp4']:
        for write in (False,True):
            r = run(ref,write)
            assert r.returncode == 2 and not dst.exists(), r.stdout
            assert 'error' in json.loads(r.stdout)
    for write in (False,True):
        r = run('same.m4b',write)
        assert r.returncode == 0, r.stdout
        report = json.loads(r.stdout)
        assert report['reference_audio'] == {'status':'equal','packets':88}
        if not write:
            assert report['planned']['requires_aac'] and not dst.exists()
    assert dst.read_bytes() == (root/'rebuild.m4b').read_bytes()
    print('Native ordinary preview and exclusive creation match Chrome.')


def exercise(root, page, url, capture=False):
    errors = []
    page.on('pageerror',lambda e:errors.append(str(e)[:120]))
    page.on('request',lambda r:errors.append(r.url[:100]) if r.url.startswith('http') else None)
    page.goto(url)
    page.set_default_timeout(8000)
    page.click('[data-mode=diff]')
    status, apply, save, summary = [page.locator('#repair-'+s) for s in ('status','apply','save','summary')]

    def preview(name, mode):
        page.click('#diff-clear')
        for i, f in enumerate((name,'target.m4b')):
            page.set_input_files(f'[data-side="{i}"] input',root/f)
        page.wait_for_selector('#diff-download:enabled')
        page.select_option('#repair-basis',mode)
        page.click('#repair-preview')

    for mode in ('original','rebuild'):
        for name in ('same.m4b','other-clock.m4b'):
            preview(name,mode)
            expect(apply).to_be_visible()
            expect(summary).to_contain_text('88 个 AAC 包')
            if capture and mode=='rebuild' and name=='same.m4b':
                page.evaluate("document.querySelector('#repair-summary').scrollIntoView({block:'center'})")
                page.screenshot(path=root/'match.png')
            apply.click()
            expect(save).to_be_visible()
            with page.expect_download() as dl:
                save.click()
            out = root/(mode+'.m4b')
            dl.value.save_as(out)
            assert chapters(out)==chapters(root/name)
            assert audio(out)==audio(root/'target.m4b')
        for name,message in [('wrong.m4b','第 1 包'),('renamed.mp4','AAC 不一致'),
                             ('muted.m4b','轨音量'),('unsupported.m4b','无法核验参考音频')]:
            preview(name,mode)
            expect(status).to_contain_text(message)
            expect(summary).to_be_empty()
            expect(apply).to_be_hidden()
            expect(save).to_be_hidden()
            if capture and name=='wrong.m4b' and mode=='rebuild':
                page.set_viewport_size({'width':390,'height':820})
                page.evaluate("document.querySelector('#repair-status').scrollIntoView({block:'center'})")
                page.screenshot(path=root/'mismatch.png')
                page.set_viewport_size({'width':1280,'height':850})

    # Hold the first AAC range request open to exercise invalidation.
    page.evaluate("""() => {
      const read=Blob.prototype.arrayBuffer
      Blob.prototype.arrayBuffer=function(){
        if (window.pause && document.querySelector('#repair-status').innerText.includes('逐包')) {
          window.pause=false
          return new Promise(resolve=>window.resumeRead=()=>resolve(read.call(this)))
        }
        return read.call(this)
      }
    }""")
    for mode, action in [('original','cancel'),('rebuild','swap')]:
        page.evaluate('window.pause=true; window.resumeRead=null')
        preview('same.m4b',mode)
        page.wait_for_function('!!window.resumeRead')
        page.evaluate("document.querySelector('#repair-apply').click()")
        if action=='cancel':
            page.click('#repair-stop')
        else:
            page.set_input_files('[data-side="0"] input',root/'wrong.m4b')
            page.wait_for_selector('#diff-download:enabled')
        page.evaluate('window.resumeRead()')
        page.wait_for_timeout(250)
        expect(apply).to_be_hidden()
        expect(save).to_be_hidden()
        expect(summary).to_be_empty()
    assert not errors,errors
    print('AAC checks passed for both modes, including late reads and a misleading extension.')


if __name__ == '__main__':
    parser = ArgumentParser()
    parser.add_argument('--native',action='store_true')
    parser.add_argument('--bundle',type=Path)
    args = parser.parse_args()
    with TemporaryDirectory() as tmp, sync_playwright() as pw:
        root = Path(tmp)
        url = ROOT/'_build/site/index.html'
        if args.bundle:
            root = args.bundle.resolve()
            url = root/'preview.html'
        else:
            fixtures(root)
        browser = pw.chromium.launch(channel='chrome',headless=True)
        exercise(root,browser.new_page(offline=True),url.as_uri(),bool(args.bundle))
        browser.close()
        if args.native:
            folder = ROOT/'examples/media_batch/_build/native/release/build'
            binary, = (p for p in folder.rglob('*') if p.name in ('media_batch','media_batch.exe')
                       and p.is_file())
            native_test(binary,root)
