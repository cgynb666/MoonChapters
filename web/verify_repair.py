
"""Black-box test of the built page. Only synthetic media generated locally."""
import json
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from playwright.sync_api import sync_playwright, expect
from mutagen.mp4 import MP4

ROOT = Path(__file__).resolve().parents[1]


def build(root):
    def fixture(name, title='例题', start=1000, flags='+faststart', seconds=3):
        path = root / name
        meta = root / 'repair.ffmeta'
        meta.write_text(';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\n'
                        f'END={start}\ntitle=开场\n[CHAPTER]\nTIMEBASE=1/1000\n'
                        f'START={start}\nEND=3000\ntitle={title}\n', encoding='utf8')
        cmd = ['ffmpeg','-nostdin','-v','error','-n','-f','lavfi','-i',
               f'anullsrc=r=48000:cl=mono:d={seconds}']
        if path.suffix == '.mp4':
            cmd += ['-f','lavfi','-i',f'testsrc2=s=160x90:r=25:d={seconds}',
                    '-i',meta,'-map','1:v','-map','0:a','-map','0:a',
                    '-disposition:a:0','default','-disposition:a:1','default',
                    '-map_chapters','2','-c:v','libx264','-bf','0']
        else:
            cmd += ['-i',meta,'-map','0:a','-map_chapters','1']
        if flags:
            cmd += ['-movflags',flags]
        subprocess.run(cmd+['-metadata','artist=Fixture','-c:a','aac',path],check=True)
        return path

    original = fixture('original.mp4')
    good = original.read_bytes()
    old, new = '例题'.encode(), '习题'.encode()
    assert good.count(old)==2 and good.index(b'chpl')<good.index(b'mdat')
    for name, at in [('nero',good.index(old)),('qt',good.rindex(old))]:
        (root/(name+'.mp4')).write_bytes(good[:at]+new+good[at+len(old):])
    (root/'both.mp4').write_bytes(good.replace(old,new))
    fixture('long.mp4','例题一')
    fixture('shift.mp4',start=1100)
    fixture('different-duration.mp4','习题',seconds=10)
    # A non-unit edit rate on the video track makes playback uncertain.
    unknown = bytearray(good)
    elst = unknown.index(b'elst')+4
    width = 4 if unknown[elst]==0 else 8
    rate = elst+8+2*width
    assert unknown[rate:rate+4]==(65536).to_bytes(4,'big')
    unknown[rate:rate+4]=(32768).to_bytes(4,'big')
    (root/'unknown.mp4').write_bytes(unknown)
    for name,flags in [('audio.m4b',''),('qt-only.m4a','+disable_chpl')]:
        p = fixture(name,flags=flags)
        assert p.read_bytes().count(old)==(2 if name.endswith('m4b') else 1)
        (root/('bad-'+name)).write_bytes(p.read_bytes().replace(old,new))
    # Point a real AV track at the chapter data. The chapter reader can
    # still see titles, but the repair reader must reject the overlap.
    bad = bytearray((root/'both.mp4').read_bytes())
    stco = bad.index(b'stco')
    start = bad.index('开场'.encode(),bad.index(b'mdat'))-2
    bad[stco+12:stco+16]=start.to_bytes(4,'big')
    (root/'overlap.mp4').write_bytes(bad)
    (root/'truncated.mp4').write_bytes(good[:64])


def streams(path):
    data=json.loads(subprocess.check_output([
        'ffprobe','-v','error','-show_streams','-show_packets','-show_data_hash','sha256',
        '-show_entries','stream=index,codec_type,codec_name,time_base,extradata_hash:'
        'packet=stream_index,pts,dts,duration,size,data_hash','-of','json',path]))
    tracks=[s for s in data['streams'] if s['codec_type'] in ('video','audio')]
    result=[]
    for s in tracks:
        packets=[p for p in data['packets'] if p['stream_index']==s['index']]
        assert s['time_base'] and s['extradata_hash'] and packets
        assert all({'pts','dts','duration','size','data_hash'}<=p.keys() for p in packets)
        result.append((s,packets))
    assert len(result)==(3 if path.suffix=='.mp4' else 1)
    return result


def prove(before, copy, expected):
    assert copy.read_bytes()==expected.read_bytes()
    tracks=streams(before)
    assert tracks==streams(copy)
    qt=json.loads(subprocess.check_output(['ffprobe','-v','error','-show_chapters','-of','json',copy]))
    assert [c['tags']['title'] for c in qt['chapters']]==['开场','例题']
    if copy.suffix!='.m4a':
        assert [(c.start,c.title) for c in MP4(copy).chapters]==[(0,'开场'),(1,'例题')]
    print(copy.name,len(tracks),'tracks',sum(len(p) for _,p in tracks),'packets verified')


def exercise(page,root,url):
    errors=[]
    page.on('pageerror',lambda e:errors.append(str(e)))
    page.on('request',lambda r:errors.append(r.url[:50]) if r.url.startswith(('http:','https:')) else None)
    page.set_default_timeout(6500)
    page.goto(url)
    page.click('[data-mode=diff]')
    status=page.locator('#repair-status')
    save=page.locator('#repair-save')
    apply=page.locator('#repair-apply')

    def load(a,b):
        page.click('#diff-clear')
        if a:
            page.set_input_files('[data-side="0"] input',root/a)
        page.set_input_files('[data-side="1"] input',root/b)
        if a:
            page.wait_for_selector('#diff-download:enabled')
        else:
            page.wait_for_selector('#repair:visible')

    def preview(source):
        page.select_option('#repair-basis',source)
        page.click('#repair-preview')
        expect(save).to_be_hidden()

    def success(a,b,source,expected,count):
        load(a,b)
        preview(source)
        expect(status).to_contain_text(f'共 {count} 处')
        expect(page.locator('#repair-rows')).to_contain_text('习题')
        summary = page.locator('#repair-summary')
        if a == 'original.mp4':
            expect(summary).to_contain_text('未核验音画')
        elif a:
            expect(summary).to_contain_text('个 AAC 包')
        else:
            expect(summary).to_be_empty()
        for width in [320,1280]:
            page.set_viewport_size({'width':width,'height':950})
            assert page.evaluate('document.documentElement.scrollWidth<=innerWidth')
        apply.click()
        expect(status).to_contain_text('校验通过')
        with page.expect_download() as d:
            save.click()
        assert '修复副本' in d.value.suggested_filename
        output=root/d.value.suggested_filename
        d.value.save_as(output)
        prove(root/b,output,root/expected)

    success('original.mp4','both.mp4','original','original.mp4',2)
    success(None,'nero.mp4','quicktime','original.mp4',1)
    success(None,'qt.mp4','nero','original.mp4',1)
    for name,count in [('audio.m4b',2),('qt-only.m4a',1)]:
        success(name,'bad-'+name,'original',name,count)
    for a,b,message in [('long','both','字节'),('shift','both','起止时间'),
                        ('original','original','无需生成'),('qt','both','冲突'),
                        ('original','different-duration','播放时长不同'),
                        ('original','overlap','重叠')]:
        load(a+'.mp4',b+'.mp4')
        preview('original')
        expect(status).to_contain_text(message)
        expect(save).to_be_hidden()
        expect(apply).to_be_hidden()

    load('unknown.mp4','both.mp4')
    preview('original')
    expect(status).to_contain_text('播放时长未能核对')
    expect(apply).to_be_visible()

    load('original.mp4','both.mp4')
    preview('original')
    expect(apply).to_be_visible()
    page.select_option('#repair-basis','quicktime')
    expect(apply).to_be_hidden()
    # A delayed file read must not restore a stale download.
    page.evaluate("""() => {
        const slice = File.prototype.slice
        File.prototype.slice = function(...args) {
          const part = slice.apply(this,args)
          // Rebuilding slices the source for Blob assembly before it reads.
          // Delay a real read, not a slice which may never be read directly.
          part.arrayBuffer = () => {
            const read = () => Blob.prototype.arrayBuffer.call(part)
            if (!window.delayRead) return read()
            window.delayRead = false
            return new Promise(resolve => { window.resumeRead = () => resolve(read()) })
          }
          return part
        }
    }""")
    for mode,action in [('original','swap'), ('original','cancel'),
                        ('original','switch'), ('original','replace'),
                        ('rebuild','cancel'), ('rebuild','replace')]:
        load('original.mp4','both.mp4')
        preview(mode)
        expect(apply).to_be_visible()
        if mode=='rebuild':
            expect(page.locator('#repair-summary')).to_contain_text('副本 2 章')
        page.evaluate('window.resumeRead = null; window.delayRead = true')
        apply.click()
        page.wait_for_function("typeof window.resumeRead === 'function'")
        if action=='replace':
            page.set_input_files('[data-side="1"] input',root/'truncated.mp4')
            expect(page.locator('#diff-notes')).to_contain_text('读取失败')
        elif action=='switch':
            page.click('[data-mode=check]')
            page.click('[data-mode=diff]')
        else:
            page.click('#diff-swap' if action=='swap' else '#repair-stop')
        page.evaluate('window.resumeRead()')
        page.evaluate('new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))')
        expect(save).to_be_hidden()
        expect(apply).to_be_hidden()
        expect(page.locator('#repair-rows')).to_be_empty()
        expect(page.locator('#repair-summary')).to_be_empty()
    assert not errors,errors
    print('Repair rejection, cancellation and network isolation passed.')


if __name__=='__main__':
    with TemporaryDirectory() as tmp, sync_playwright() as pw:
        root=Path(tmp)
        build(root)
        browser=pw.chromium.launch(channel='chrome',headless=True)
        try:
            exercise(browser.new_page(offline=True),root,(ROOT/'_build/site/index.html').as_uri())
        finally:
            browser.close()
