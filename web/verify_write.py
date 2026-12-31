"""Author a new chapter track and edit it again through the offline page."""
import json
import shutil
from argparse import ArgumentParser
from fractions import Fraction
from pathlib import Path
from tempfile import TemporaryDirectory

from playwright.sync_api import sync_playwright, expect
from mutagen.mp4 import MP4
from verify_rebuild import ROOT, FF, build, chapters, run
from verify_long import boxes

TEXT = '00:00 开场 #1=A;B\\\n00:01 练习😀\n00:02 练习😀'
TITLES = ['开场 #1=A;B\\','练习😀','练习😀']


def make_inputs(root):
    build(root)
    for name,flags in [('plain.m4b',[]),('plain.mp4',['-movflags','+faststart'])]:
        video=['-f','lavfi','-i','testsrc2=s=160x90:r=25:d=3.2',
               '-map','1:v','-map','0:a','-c:v','libx264','-bf','2'] if name.endswith('mp4') else []
        run(*FF,'-f','lavfi','-i','anullsrc=r=48000:cl=mono:d=3.2',
            *video,*flags,'-c:a','aac','-metadata','artist=演示',root/name)
        assert not chapters(root/name)
    raw=bytearray((root/'plain.m4b').read_bytes())
    mv=raw.index(b'mvhd')
    end=mv-4+int.from_bytes(raw[mv-4:mv],'big')
    raw[end-4:end]=bytes(4)
    (root/'bad-id.m4b').write_bytes(raw)
    (root/'toc.txt').write_text('\ufeff'+TEXT,encoding='utf8')
    (root/'bad.txt').write_bytes(b'\xff\xfe\x00')


def packets(path):
    info=json.loads(run('ffprobe','-v','error','-show_streams','-show_packets',
        '-show_data_hash','sha256','-show_entries',
        'stream=index,codec_type,codec_name,extradata_hash,time_base:'
        'packet=stream_index,pts,dts,duration,size,data_hash','-of','json',path))
    tracks=[]
    for s in info['streams']:
        if s['codec_type'] not in ('video','audio'):
            continue
        pk=[p for p in info['packets'] if p['stream_index']==s['index']]
        assert pk and s['extradata_hash']
        assert all({'pts','dts','duration','size','data_hash'}<=p.keys() for p in pk)
        tracks.append((s,pk))
    assert tracks
    return tracks


def check_chunk_tables(path, first_title):
    # These small fixtures have one normal-sized mdat and a single text track.
    raw = path.read_bytes()
    top = list(boxes(raw))
    start = 8
    for kind, body in top:
        if kind == b'mdat':
            break
        start += 8 + len(body)
    end = start + len(dict(top)[b'mdat'])
    seen = []
    for kind,track in boxes(dict(top)[b'moov']):
        if kind != b'trak':
            continue
        mdia = dict(boxes(dict(boxes(track))[b'mdia']))
        handler = mdia[b'hdlr'][8:12]
        table = dict(boxes(dict(boxes(mdia[b'minf']))[b'stbl']))
        seen.append(handler)
        if handler == b'text':
            assert b'co64' not in table
            stco = table[b'stco']
            assert len(stco)==12 and int.from_bytes(stco[4:8],'big')==1
            offset = int.from_bytes(stco[8:12],'big')
            title = first_title.encode('utf8')
            prefix = len(title).to_bytes(2,'big') + title
            assert start <= offset and offset+len(prefix) <= end
            assert raw[offset:offset+len(prefix)] == prefix
        else:
            assert handler in (b'soun', b'vide')
            assert b'co64' in table and b'stco' not in table
    assert seen.count(b'text')==1 and b'soun' in seen


def verify(before,after,titles,end):
    check_chunk_tables(after,titles[0])
    actual=chapters(after)
    assert actual==[(Fraction(i),Fraction(i+1) if i+1<len(titles) else end,title)
                    for i,title in enumerate(titles)],actual
    assert MP4(before).tags==MP4(after).tags
    if MP4(before).chapters:
        assert [(x.start,x.title) for x in MP4(after).chapters]==list(enumerate(titles))
    tracks=packets(before)
    assert tracks==packets(after)
    run('ffmpeg','-nostdin','-v','error','-xerror','-i',after,
        '-map','0:a?','-map','0:v?','-f','null','-')
    print(before.name,'->',after.name,len(actual),'chapters,',
          sum(len(p) for s,p in tracks),'AV packets verified and decoded.')


def exercise(page,root,url):
    errors=[]
    page.on('pageerror',lambda e:errors.append(str(e)))
    page.on('request',lambda r:errors.append(r.url) if r.url.startswith(('https:','http:')) else None)
    page.set_default_timeout(8000)
    page.goto(url)
    page.click('[data-mode=write]')
    file=page.locator('[data-side="1"] input')
    toc=page.locator('#write-text')
    preview=page.locator('#repair-preview')
    apply=page.locator('#repair-apply')
    save=page.locator('#repair-save')
    status=page.locator('#repair-status')
    summary=page.locator('#repair-summary')
    expect(preview).to_be_disabled()
    page.set_input_files('#write-file',root/'bad.txt')
    expect(page.locator('#diff-error')).to_contain_text('UTF-8')
    page.set_input_files('#write-file',root/'toc.txt')
    expect(toc).to_have_value(TEXT)

    for i,(name,new) in enumerate([('plain.m4b',True),('plain.mp4',True),
                                    ('original.mp4',False),('out-0.m4b',False)]):
        before=root/name
        raw=before.read_bytes()
        if i==1:
            file.evaluate("(e)=>e.addEventListener('change',()=>{window.movie=e.files[0]}, {capture:true,once:true})")
        file.set_input_files(before)
        expect(save).to_be_hidden()
        if i==3:
            toc.fill('00:00 <b>Test</b>\n00:01 总结')
        preview.click()
        expect(apply).to_be_visible()
        if new:
            expect(summary).to_contain_text('新增 QuickTime')
        if i!=2:
            expect(status).to_contain_text('00:03.200（16/5 秒）')
            expect(page.locator('#repair-rows')).to_contain_text('00:03.200（16/5 秒）')
        if i==3:
            expect(page.locator('#repair-rows bdi b')).to_have_count(0)
        for width in [320,390,821,1280]:
            page.set_viewport_size({'width':width,'height':920})
            assert page.evaluate('document.documentElement.scrollWidth<=innerWidth')
        apply.click()
        expect(status).to_contain_text('校验通过')
        with page.expect_download() as d:
            save.click()
        assert d.value.suggested_filename.endswith('-章节副本'+before.suffix)
        output=root/(f'out-{i}'+before.suffix)
        d.value.save_as(output)
        assert before.read_bytes()==raw
        verify(before,output,TITLES if i!=3 else ['<b>Test</b>','总结'],
               Fraction(3) if i==2 else Fraction(16,5))

    for text,why in [('00:01 无首章','00:00'),('00:00 A\n00:04 B','早于'),
                     ('00:00 A\n00:00 B','未递增'),(TEXT,'无需重建')]:
        toc.fill(text)
        expect(save).to_be_hidden()
        preview.click()
        expect(status).to_contain_text(why)
        expect(apply).to_be_hidden()

    for name,why in [('bad-id.m4b','编号'),('unknown.mp4','时长'),('overlap.mp4','重叠')]:
        file.set_input_files(root/name)
        preview.click()
        expect(status).to_contain_text(why)
        expect(save).to_be_hidden()
        expect(apply).to_be_hidden()

    file.set_input_files(root/'plain.mp4')
    preview.click()
    expect(apply).to_be_visible()
    toc.fill('00:00 修改')
    expect(apply).to_be_hidden()
    expect(summary).to_be_empty()
    preview.click()
    expect(apply).to_be_visible()
    page.click('[data-mode=diff]')
    expect(page.locator('#repair')).to_be_hidden()
    page.click('[data-mode=write]')
    expect(toc).to_have_value('00:00 修改')
    expect(apply).to_be_hidden()
    expect(save).to_be_hidden()
    # A failed import must not silently pair the previous draft with a new file.
    page.on('dialog',lambda d:d.accept())
    page.set_input_files('#write-file',root/'bad.txt')
    expect(page.locator('#diff-error')).to_contain_text('已保留')
    file.set_input_files(root/'plain.m4b')
    expect(page.locator('[data-side="1"] .diff-pick')).to_contain_text('时长')
    expect(preview).to_be_disabled()
    expect(toc).to_have_value('00:00 修改')
    page.evaluate("""() => {
      const dt=new DataTransfer()
      dt.items.add(new File(['00:00 拖入'], '目录.txt'))
      dt.items.add(window.movie)
      document.body.dispatchEvent(new DragEvent('drop',{bubbles:true,dataTransfer:dt}))
    }""")
    expect(toc).to_have_value('00:00 拖入')
    preview.click()
    expect(apply).to_be_visible()
    expect(page.locator('[data-side="1"] .diff-pick')).to_contain_text('plain.mp4')
    # Simulate slow TXT reads finishing after an edit or a tab change.
    page.evaluate("""() => {
      const read=File.prototype.arrayBuffer
      File.prototype.arrayBuffer=function(){
        if (!this.name.endsWith('.txt')) return read.call(this)
        return new Promise(resolve=>{window.finishText=()=>resolve(read.call(this))})
      }
    }""")
    page.set_input_files('#write-file',root/'toc.txt')
    expect(apply).to_be_hidden()
    expect(preview).to_be_disabled()
    toc.fill('00:00 新编辑')
    page.evaluate('finishText()')
    expect(toc).to_have_value('00:00 新编辑')
    expect(preview).to_be_enabled()
    page.set_input_files('#write-file',root/'toc.txt')
    page.click('[data-mode=diff]')
    page.evaluate('finishText()')
    page.click('[data-mode=write]')
    expect(toc).to_have_value('00:00 新编辑')
    expect(preview).to_be_disabled()
    expect(page.locator('#diff-error')).to_contain_text('停止读取')
    expect(save).to_be_hidden()
    assert not errors,errors
    print('TOC creation, replacement, validation, isolation and stale controls passed.')


if __name__=='__main__':
    ap=ArgumentParser()
    ap.add_argument('--capture', type=Path, help='new directory for the four verified downloads')
    args=ap.parse_args()
    if args.capture and args.capture.exists():
        ap.error('choose a new directory')
    with TemporaryDirectory() as tmp,sync_playwright() as pw:
        root=Path(tmp)
        make_inputs(root)
        browser=pw.chromium.launch(channel='chrome',headless=True)
        try:
            exercise(browser.new_page(offline=True),root,(ROOT/'_build/site/index.html').as_uri())
        finally:
            browser.close()
        if args.capture:
            outputs=sorted(root.glob('out-*.*'))
            assert len(outputs)==4
            args.capture.mkdir(parents=True)
            for output in outputs:
                shutil.copyfile(output,args.capture/output.name)
