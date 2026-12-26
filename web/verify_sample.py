"""Verify the actual one-click download in an offline browser, then independently decode it."""
from pathlib import Path
from tempfile import TemporaryDirectory

from mutagen.mp4 import MP4
from playwright.sync_api import expect, sync_playwright
from verify_write import ROOT, chapters, packets, run

EXPECTED = [(0,3,'峨眉月'),(3,6,'上弦月'),(6,9,'满月'),(9,12,'下弦月')]
FAULTY = [(0,6,'峨眉月'),(6,10,'满月'),(10,12,'下弦月')]


def verify_movie(path, expected):
    assert chapters(path)==expected
    media=MP4(path)
    nero=[(c.start,c.title) for c in media.chapters]
    assert nero==[(a,t) for a,b,t in expected],nero
    run('ffmpeg','-nostdin','-v','error','-xerror','-i',path,
        '-map','0:v','-map','0:a','-f','null','-')
    return packets(path)


def exercise(page, root, url):
    errors, network, downloads = [], [], []
    page.on('pageerror',lambda e:errors.append(str(e)[:180]))
    page.on('request',lambda r:network.append(r.url) if r.url.startswith(('https:','http:')) else None)
    page.on('download',lambda d:downloads.append(d.suggested_filename))
    page.set_default_timeout(10000)
    page.add_init_script("""
      const create=URL.createObjectURL, revoke=URL.revokeObjectURL
      window.links=new Set()
      URL.createObjectURL=blob=>{const u=create(blob); links.add(u); return u}
      URL.revokeObjectURL=u=>{links.delete(u);revoke(u)}
      const Native=Blob
      window.Blob=class extends Native {
        constructor(parts,opts) {
          super(parts,opts)
          if (window.corrupt && parts.length>1 && this.type==='video/mp4') {
            const end=this.size-1
            return new Native([this.slice(0,end),new Uint8Array([255])],opts)
          }
        }
        slice(...args) {
          const b=super.slice(...args)
          if (window.slow && this.type==='video/mp4') {
            window.slow=false
            b.arrayBuffer=()=>new Promise(resolve=>{
              window.resumeRead=()=>resolve(Native.prototype.arrayBuffer.call(b))
            })
          }
          return b
        }
      }
    """)
    page.goto(url)
    page.fill('#left','00:00 私人草稿')
    open_demo=page.locator('#try-sample')
    dlg=page.locator('#tour')
    film=page.locator('#tour-film')
    copy=page.locator('#tour-copy')
    open_demo.click()
    expect(dlg).to_have_attribute('data-result','verified')
    expect(page.locator('#tour-counters')).to_contain_text('1 处漏章1 处偏移')
    expect(page.locator('#tour-rows tr')).to_have_count(4)
    expect(page.locator('#tour-rows tr').nth(1)).to_contain_text('缺失')
    expect(page.locator('#tour-rows tr').last).to_contain_text('晚 1 秒')
    expect(page.locator('#tour-status')).to_contain_text('4 章')
    page.wait_for_function('document.querySelector("#tour-film").readyState>=2')
    assert film.evaluate('v=>v.paused && v.duration===12')
    for w in (320,390,720,761,1024,1280):
        page.set_viewport_size({'width':w,'height':830})
        assert dlg.evaluate('d=>d.scrollWidth<=d.clientWidth && document.documentElement.scrollWidth<=innerWidth'),w
    for label,t in [('修复前 下弦月 00:10',10),('修复后 下弦月 00:09',9),('修复后 上弦月 00:03',3)]:
        dlg.get_by_role('button',name=label).click()
        page.wait_for_function("""t=>{
          const v=document.querySelector('#tour-film')
          return !v.seeking && v.paused && Math.abs(v.currentTime-t)<.01
        }""",arg=t)
    assert not downloads
    for key,name in [('original','before.mp4'),('txt','outline.txt'),('copy','after.mp4')]:
        with page.expect_download() as action:
            page.click('#tour-'+key)
        action.value.save_as(root/name)
    assert len(downloads)==3 and len(set(downloads))==3
    assert (root/'outline.txt').read_text(encoding='utf8').splitlines()==[
        f'00:0{a} {t}' for a,b,t in EXPECTED]
    tracks=verify_movie(root/'before.mp4',FAULTY)
    assert tracks==verify_movie(root/'after.mp4',EXPECTED)
    print('Sample verified, both chapter tables, full decode, identical packets:',
          [(s['codec_type'],len(pk)) for s,pk in tracks])
    page.keyboard.press('Control+Enter')
    page.keyboard.press('Escape')
    page.wait_for_function('links.size===0')
    expect(page.locator('#left')).to_have_value('00:00 私人草稿')
    expect(open_demo).to_be_focused()

    # Hold a real read across close/reopen and corrupt only the generated copy.
    page.click('[data-mode=write]')
    page.fill('#write-text','00:00 我的目录')
    page.set_input_files('[data-side="1"] input',root/'before.mp4')
    page.click('#repair-preview')
    page.click('#repair-apply')
    expect(page.locator('#repair-save')).to_be_visible()
    page.evaluate('window.slow=true')
    open_demo.click()
    page.wait_for_function('!!window.resumeRead')
    expect(copy).to_be_hidden()
    page.click('#tour-close')
    page.wait_for_function('links.size===0')
    page.evaluate('window.corrupt=true')
    open_demo.click()
    expect(dlg).to_have_attribute('data-result','failed')
    expect(page.locator('#tour-proof')).to_contain_text('重建计划不符')
    page.evaluate('window.resumeRead()')
    expect(copy).to_be_hidden()
    assert not copy.get_attribute('href')
    page.click('#tour-close')
    page.wait_for_function('links.size===0')
    page.evaluate('window.corrupt=false')
    open_demo.click()
    expect(copy).to_be_visible()
    page.keyboard.press('Escape')
    page.wait_for_function('links.size===0')
    expect(page.locator('#write-text')).to_have_value('00:00 我的目录')
    expect(page.locator('#repair-save')).to_be_visible()
    assert not errors and not network,(errors,network)
    print('Passed seek, cancellation, tamper rejection, repeat, editor isolation and offline checks.')


if __name__=='__main__':
    with TemporaryDirectory() as tmp, sync_playwright() as pw:
        browser=pw.chromium.launch(channel='chrome',headless=True)
        try:
            exercise(browser.new_page(offline=True),Path(tmp),(ROOT/'_build/site/index.html').as_uri())
        finally:
            browser.close()
