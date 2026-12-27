"""Check actual downloads using independent chapter and packet readers."""
from fractions import Fraction
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from mutagen.mp4 import MP4
from playwright.sync_api import expect, sync_playwright
from verify_repair import build, streams, ROOT

sys.path.insert(0, str(ROOT))
from verify_mp4 import FF, number, rewrite, run, make_box


def audio(root, name, titles, markers):
    meta = root / 'chapters.ffmeta'
    assert len(markers) == len(titles)+1
    meta.write_text(';FFMETADATA1\n' + ''.join(
        f'[CHAPTER]\nTIMEBASE=1/1000\nSTART={s}\nEND={e}\ntitle={title}\n'
        for title,s,e in zip(titles,markers,markers[1:])),encoding='utf8')
    path = root / name
    run(*FF,'-f','lavfi','-i',f'anullsrc=r=48000:cl=mono:d={markers[-1]/1000}',
        '-i',meta,'-map','0:a','-map_chapters','1','-c:a','aac',path)
    return path


def split_audio(path, front):
    """Distribute three real text samples between AAC chunks, including a trailing AV chunk."""
    raw = path.read_bytes()
    moov = raw.index(b'moov')-4
    start = raw.index(b'mdat')+4
    assert start < moov
    audio, text = raw[moov:].split(b'trak')[1:]
    assert b'soun' in audio and b'text' in text

    def field(b, tag, offset):
        i = b.index(tag)+offset
        return int.from_bytes(b[i:i+4], 'big')

    def sizes(b):
        fixed = field(b,b'stsz',8)
        n = field(b,b'stsz',12)
        return [fixed or field(b,b'stsz',16+4*i) for i in range(n)]

    ts, av = sizes(text), sizes(audio)
    assert len(ts)==3 and len(av)>2
    data, offsets = bytearray(), [[],[]]
    for i in range(3):
        for j,(track,lengths) in enumerate(((audio,av),(text,ts))):
            assert field(track,b'stco',8)==1
            at = field(track,b'stco',12)+sum(lengths[:i])
            offsets[j].append(len(data))
            length = lengths[i] if i<2 else sum(lengths[i:])
            data.extend(raw[at:at+length])
    assert len(data)==moov-start

    def movie(base):
        track = -1
        def remap(k,b):
            nonlocal track
            if k==b'stsc':
                track+=1
                runs = [1,1,1,1] if track else [2,1,1,1,3,len(av)-2,1]
                b=number(0)+b''.join(number(x) for x in runs)
            if k==b'stco':
                b=number(0)+number(3)+b''.join(number(x+base) for x in offsets[track])
            return k,b
        return rewrite(raw[moov:],remap)

    head = raw[:start-8]
    mdat = make_box(b'mdat',data)
    if front:
        return head+movie(start+len(movie(0)))+mdat
    return head+mdat+movie(start)


def compatibility(root):
    for front in (True, False):
        path=root/('front.m4b' if front else 'back.m4b')
        path.write_bytes(split_audio(root/'three.m4b',front))
        assert streams(path)==streams(root/'three.m4b')
    meta = root/'short.ffmeta'
    meta.write_text(';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\nEND=2976\ntitle= Intro\n',encoding='utf8')
    run(*FF,'-f','lavfi','-i','anullsrc=r=48000:cl=mono:d=3','-i',meta,
        '-map','0:a','-map_chapters','1','-c:a','aac',root/'short.m4b')
    assert chapters(root/'short.m4b')[-1][1]==Fraction(2976,1000)
    raw=(root/'audio.m4b').read_bytes()
    def add_meta(k,b):
        if k==b'trak':
            b+=make_box(b'udta',make_box(b'name',b'Track name'))
        if k==b'moov':
            b+=make_box(b'meta',number(0)+make_box(b'hdlr',bytes(8)+b'mdir'+bytes(12))
                        +make_box(b'ilst',b''))
        return k,b
    tagged = rewrite(raw,add_meta)
    (root/'tagged.m4b').write_bytes(tagged)
    (root/'bad-meta.m4b').write_bytes(tagged.replace(b'mdir'+bytes(12)+number(8)+b'ilst',
                                               b'mdir'+bytes(12)+number(8)+b'iloc'))
    raw=bytearray((root/'short.m4b').read_bytes())
    mv=raw.index(b'mvhd')+4
    width=4 if raw[mv]==0 else 8
    at=mv+8+2*width
    raw[at+width-1] ^= 1
    (root/'bad-clock.m4b').write_bytes(raw)
    (root/'unsafe.m4b').write_bytes(tagged.replace(b'nameTrack name',b'ilocTrack name'))


def fixtures(root):
    build(root)
    audio(root,'three.m4b',['开场','练习😀','练习😀'],[0,625,2125,3000])
    compatibility(root)
    titles = [f'{i:03d}' for i in range(1,29)]
    markers = list(range(0,28001,1000))
    audio(root,'book.m4b',titles,markers)
    titles[1]='028'
    file = audio(root,'broken.m4b',titles,markers)
    seen = []

    # Synthetic same-count failure. The chapter stts must still sum to 28 s.
    def corrupt(kind,body):
        if kind==b'stts' and body[4:12]==number(1)+number(28):
            tick=int.from_bytes(body[12:16],'big')
            body=body[:4]+b''.join(number(i) for i in [3,1,0,1,2*tick,26,tick])
            seen.append(kind)
        if kind==b'chpl':
            assert body[8]==28 and body[21:29]==number(10000000,8)
            body=body[:21]+number(0,8)+body[29:]
            seen.append(kind)
        return kind,body

    raw=file.read_bytes()
    assert raw.index(b'mdat') < raw.index(b'moov')
    file.write_bytes(rewrite(raw,corrupt))
    assert len(seen)==2
    # An unknown top-level offset structure must block rebuilding.
    raw=(root/'audio.m4b').read_bytes()
    (root/'unsupported.m4b').write_bytes(raw+number(8)+b'sidx')


def chapters(path):
    data=json.loads(subprocess.check_output([
        'ffprobe','-v','error','-show_chapters','-of','json',path]))
    return [(c['start']*Fraction(c['time_base']),c['end']*Fraction(c['time_base']),
             c['tags']['title']) for c in data['chapters']]


def prove(reference, before, after):
    expected=chapters(reference)
    assert chapters(after)==expected
    raw=before.read_bytes()
    output=after.read_bytes()
    front=lambda data:data.index(b'moov')<data.index(b'mdat')
    assert front(raw)==front(output)
    assert b'co64' in output
    if b'chpl' in raw:
        assert [(c.start,c.title) for c in MP4(after).chapters]==[
            (float(start),title) for start,end,title in expected]
    else:
        assert b'chpl' not in output
    assert MP4(after).tags==MP4(before).tags
    tracks=streams(before)
    assert streams(after)==tracks
    print(reference.name,'->',before.name,len(expected),'chapters,',
          sum(len(p) for _,p in tracks),'AV packets verified')
    return len(expected)


def exercise(page,root,url):
    errors=[]
    page.on('pageerror',lambda e:errors.append(str(e)[:150]))
    page.on('request',lambda r:errors.append(r.url[:50]) if r.url.startswith(('http:','https:')) else None)
    page.set_default_timeout(8000)
    page.goto(url)
    page.click('[data-mode=diff]')
    save=page.locator('#repair-save')
    status=page.locator('#repair-status')
    apply=page.locator('#repair-apply')

    summary=page.locator('#repair-summary')

    def preview(a,b):
        page.click('#diff-clear')
        expect(summary).to_be_empty()
        for i,f in enumerate((a,b)):
            page.set_input_files(f'[data-side="{i}"] input',root/f)
        page.wait_for_selector('#diff-download:enabled')
        page.select_option('#repair-basis','rebuild')
        page.click('#repair-preview')
        expect(save).to_be_hidden()

    for i,(a,b,count) in enumerate([
            ('book.m4b','broken.m4b',28),('long.mp4','original.mp4',2),
            ('shift.mp4','original.mp4',2),('three.m4b','original.mp4',3),
            ('audio.m4b','three.m4b',2),('three.m4b','qt-only.m4a',3),
            ('original.mp4','nero.mp4',2),('audio.m4b','front.m4b',2),
            ('audio.m4b','back.m4b',2),('three.m4b','short.m4b',3),
            ('three.m4b','tagged.m4b',3)]):
        preview(a,b)
        expect(apply).to_be_visible()
        expect(summary).to_contain_text(f'副本 {count} 章')
        if b in ('front.m4b','back.m4b'):
            expect(summary).to_contain_text('分散在 3 段')
        if a.endswith('.mp4') or b.endswith('.mp4'):
            expect(summary).to_contain_text('未核验音画')
        else:
            expect(summary).to_contain_text('个 AAC 包')
        if b=='short.m4b':
            expect(summary).to_contain_text('延长到片尾')
        if b=='nero.mp4':
            expect(page.locator('#repair-rows')).to_contain_text('Nero 第 2 章')
            expect(page.locator('#repair-rows')).to_contain_text('习题')
        for w in (320,390,1280):
            page.set_viewport_size({'width':w,'height':880})
            assert page.evaluate('document.documentElement.scrollWidth<=innerWidth')
            if b in ('front.m4b','back.m4b'):
                # Measure the actual scroll viewport, not the page height.
                assert page.locator('#repair-rows').evaluate("""list => {
                  const second=list.querySelectorAll('.audit-line')[1]
                  const note=document.querySelector('#repair-summary .rebuild-count')
                  const top=note.getBoundingClientRect().top
                  const fits=second.getBoundingClientRect().bottom<=list.getBoundingClientRect().bottom
                  list.scrollTop=list.scrollHeight
                  const fixed=note.getBoundingClientRect().top===top
                  list.scrollTop=0
                  return fits && fixed
                }"""), (b,w)
        apply.click()
        expect(status).to_contain_text('校验通过')
        with page.expect_download() as d:
            save.click()
        out=root/(f'copy-{i}'+Path(b).suffix)
        d.value.save_as(out)
        assert prove(root/a,root/b,out)==count
        if b in ('front.m4b','back.m4b'):
            assert '练习😀'.encode() not in out.read_bytes()
        if b=='tagged.m4b':
            assert out.read_bytes().count(b'Track name')==2
        if i==0:
            assert [title for _,_,title in chapters(out)]==[f'{n:03d}' for n in range(1,29)]
        if i==3:
            # Feed the new co64 file back in and shrink its sample area.
            preview('original.mp4',out.name)
            apply.click()
            with page.expect_download() as d:
                save.click()
            again=root/'again.mp4'
            d.value.save_as(again)
            assert prove(root/'original.mp4',out,again)==2

    for a,b,reason in [('original.mp4','overlap.mp4','重叠'),
                       ('original.mp4','original.mp4','无需重建'),
                       ('original.mp4','different-duration.mp4','播放时长'),
                       ('unknown.mp4','both.mp4','播放时长'),
                       ('three.m4b','unsupported.m4b','顶层盒'),
                       ('three.m4b','unsafe.m4b','轨道元数据'),
                       ('three.m4b','bad-meta.m4b','元数据'),
                       ('three.m4b','bad-clock.m4b','影片与播放时长'),
                       ('broken.m4b','book.m4b','原件必须')]:
        preview(a,b)
        expect(status).to_contain_text(reason)
        expect(apply).to_be_hidden()
        expect(save).to_be_hidden()

    # Model a trailing 1 GiB free box for preview only, without allocating it.
    page.evaluate("""() => {
      const input=document.querySelector('[data-side="1"] input')
      input.addEventListener('change',()=>{
        const file=input.files[0], size=file.size, slice=file.slice.bind(file)
        Object.defineProperty(file,'size',{value:size+2**30})
        file.slice=(start,end)=>start===size && end===size+8
          ? new Blob([new Uint8Array([64,0,0,0,102,114,101,101])])
          : slice(start,end)
      },{capture:true,once:true})
    }""")
    preview('three.m4b','original.mp4')
    expect(apply).to_be_visible()
    expect(status).to_contain_text('media_batch --rebuild')
    preview('book.m4b','broken.m4b')
    expect(apply).to_be_visible()
    expect(status).not_to_contain_text('1 GiB')
    page.select_option('#repair-basis','original')
    expect(apply).to_be_hidden()
    expect(page.locator('#repair-rows')).to_be_empty()
    expect(summary).to_be_empty()
    preview('three.m4b','original.mp4')
    expect(apply).to_be_visible()
    page.evaluate("""() => {
      const B=window.Blob
      window.Blob=class extends B {
        constructor(parts,opts) {
          const x=new B(parts,opts)
          super([new Uint8Array([255]),x.slice(1)],opts)
        }
      }
    }""")
    apply.click()
    expect(status).to_contain_text('副本与重建计划不符')
    expect(save).to_be_hidden()
    assert not errors,errors
    print('Rebuild refusal, plan invalidation, corruption and offline checks passed.')


if __name__=='__main__':
    with TemporaryDirectory() as tmp, sync_playwright() as pw:
        root=Path(tmp)
        fixtures(root)
        browser=pw.chromium.launch(channel='chrome',headless=True)
        try:
            exercise(browser.new_page(offline=True),root,(ROOT/'_build/site/index.html').as_uri())
        finally:
            browser.close()
