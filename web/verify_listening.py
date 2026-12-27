"""Exercise the embedded recordings offline, with independent readers."""
from argparse import ArgumentParser
from base64 import b64encode
from pathlib import Path
from tempfile import TemporaryDirectory

from playwright.sync_api import sync_playwright, expect
from verify_long import ROOT, audio, chapters, ff, inspect, nero


def verify(browser, folder, site, samples, capture):
    errors, downloads = [], []
    page = browser.new_page(offline=True)
    page.on('request', lambda req: errors.append(req.url[:80]) if req.url.startswith('http') else None)
    page.on('pageerror', lambda e: errors.append(str(e)[:120]))
    page.on('download', lambda x: downloads.append(x.suggested_filename))
    page.set_default_timeout(8000)
    page.add_init_script("""{
      const create=URL.createObjectURL, revoke=URL.revokeObjectURL
      const live=window.live=new Set()
      URL.createObjectURL=function(b){const u=create(b);live.add(u);return u}
      URL.revokeObjectURL=function(u){live.delete(u);revoke(u)}
      const read=Blob.prototype.arrayBuffer
      Blob.prototype.arrayBuffer=function(){
        if(window.delay && document.querySelector('#listen').dataset.result==='checking'){
          window.delay=false
          return new Promise(resolve=>window.resumeRead=()=>resolve(read.call(this)))
        }
        return read.call(this)
      }
    }""")
    page.goto(site.as_uri())
    dlg, save = page.locator('#listen'), page.locator('#listen-save')
    def state(result):
        expect(dlg).to_have_attribute('data-result',result)
    def choose(letter,result):
        page.click('#listen-'+letter)
        state(result)
        if result!='verified':
            expect(save).to_be_hidden()
            assert save.get_attribute('href') is None
    def open_modal():
        page.click('#try-listen')
        state('ready')
    if capture:
        page.screenshot(path=folder/'home.png')
    page.fill('#left','00:00 私人草稿')
    open_modal()
    choose('a','blocked')
    expect(dlg).to_contain_text('第 1 包')
    if capture:
        dlg.screenshot(path=folder/'a.png')
    choose('b','verified')
    expect(dlg).to_contain_text('131 个 AAC 包')
    expect(page.locator('#listen-chapters li')).to_have_count(3)
    if capture:
        dlg.screenshot(path=folder/'b.png')
    for w in (320,390,720,820,1024,1280):
        page.set_viewport_size({'width':w,'height':800})
        assert dlg.evaluate('d=>d.scrollWidth<=d.clientWidth && document.documentElement.scrollWidth<=innerWidth'),w
        if capture and w in (320,390):
            page.screenshot(path=folder/(str(w)+'.png'))
    assert not downloads
    files = ['damaged.m4b','take-a.m4b','take-b.m4b','restored.m4b']
    for i,name in enumerate(files):
        with page.expect_download() as dl:
            dlg.locator('a[download]').nth(i).click()
        dl.value.save_as(folder/name)
        if i<3:
            assert (folder/name).read_bytes()==(samples/name).read_bytes()
    bad, a, b, restored = [folder/n for n in files]
    assert audio(a)!=audio(b)==audio(bad)==audio(restored)
    assert len(chapters(bad))==1
    assert chapters(b)==chapters(restored)==[(0,1,'序章'),(1,4,'潮起'),(4,6,'归航')]
    assert nero(b)==nero(restored)
    head, before=inspect(bad)
    after_head, after=inspect(restored)
    assert head==after_head and before['chapter_hz']==10**9 and after['chapter_hz']==1000
    ff('-xerror','-i',restored,'-map','0:a','-f','null','-')
    print('Recovered 1 -> 3, both tables, movie header and 131 packets verified, full decode OK.')
    # Revoke already verified downloads. An obsolete read cannot re-enable them.
    for close in [False,True]:
        page.evaluate('window.delay=true; window.resumeRead=null')
        page.click('#listen-b')
        page.wait_for_function('!!window.resumeRead')
        expect(save).to_be_hidden()
        if close:
            page.keyboard.press('Escape')
            expect(dlg).not_to_be_visible()
            open_modal()
        choose('a','blocked')
        page.evaluate('window.resumeRead()')
        page.wait_for_timeout(200)
        state('blocked')
        expect(save).to_be_hidden()
    # A patched host that corrupts a single output byte must not get a download.
    page.evaluate("""() => {
      const Real=Blob
      window.Blob=class extends Real {
        constructor(parts,opts){
          super(parts,opts)
          if(parts.length>1 && opts?.type==='audio/mp4')
            return new Real([new Uint8Array([255]),this.slice(1)],opts)
        }
      }
    }""")
    choose('b','failed')
    expect(dlg).to_contain_text('副本与重建计划不符')
    page.click('#listen-close')
    page.wait_for_function('window.live.size===0')
    expect(page.locator('#left')).to_have_value('00:00 私人草稿')

    # Follow the in-dialog instructions with the two actual downloads.
    page.click('[data-mode=diff]')
    for i,path in enumerate((bad,restored)):
        page.set_input_files(f'[data-side="{i}"] input',path)
        expect(page.locator(f'[data-side="{i}"]')).to_contain_text(f'QuickTime {1+2*i} 章')
    expect(page.locator('#diff-notes')).to_contain_text('发现变化')
    expect(page.locator('#diff-groups')).to_contain_text('潮起')
    expect(page.locator('#diff-groups')).to_contain_text('归航')

    # Swap actual embedded bytes, leaving labels and code unchanged.
    text = site.read_text(encoding='utf8')
    aa,bb = [b64encode(f.read_bytes()).decode() for f in (a,b)]
    assert text.count(aa)==text.count(bb)==1
    with TemporaryDirectory() as tmp:
        swapped=Path(tmp)/'swapped.html'
        swapped.write_text(text.replace(aa,'__swap__').replace(bb,aa).replace('__swap__',bb),encoding='utf8')
        page.goto(swapped.as_uri())
        open_modal()
        choose('a','verified')
        choose('b','blocked')
    assert not errors and len(downloads)==4, (errors,downloads)
    page.close()
    print('Swapped files reversed the verdicts. Late reads, tamper, draft isolation and offline checks passed.')


if __name__=='__main__':
    parser=ArgumentParser()
    parser.add_argument('--bundle',type=Path)
    args=parser.parse_args()
    with TemporaryDirectory() as tmp, sync_playwright() as pw:
        folder,site,samples=Path(tmp),ROOT/'_build/site/index.html',ROOT/'web/sample'
        if args.bundle:
            folder=args.bundle.resolve()
            site,samples=folder/'preview.html',folder/'inputs'
        browser=pw.chromium.launch(channel='chrome',headless=True)
        verify(browser,folder,site,samples,bool(args.bundle))
        browser.close()
