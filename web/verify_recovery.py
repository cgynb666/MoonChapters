"""Prove single-input recovery using the actual offline page and independent readers.

Optional --damaged/--oracle files are never embedded. Only the damaged file
enters the browser. The oracle is consulted *after* the copy is downloaded.
"""
from argparse import ArgumentParser
from base64 import b64encode
from fractions import Fraction
from hashlib import sha256
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from mutagen import version as mutagen_version
from mutagen.mp4 import MP4
from playwright.sync_api import sync_playwright, expect
from verify_long import ROOT, audio, boxes, chapters, ff, inspect, nero


def qt_count(path):
    # ffprobe's chapter view can mix both indexes. Count physical samples.
    movie = dict(boxes(path.read_bytes()))[b'moov']
    rows = []
    for name, body in boxes(movie):
        if name != b'trak':
            continue
        mdia = dict(boxes(dict(boxes(body))[b'mdia']))
        if mdia[b'hdlr'][8:12] == b'text':
            table = dict(boxes(dict(boxes(mdia[b'minf']))[b'stbl']))
            rows.append(int.from_bytes(table[b'stsz'][8:12], 'big'))
    count, = rows
    return count


def headers(path):
    movie = dict(boxes(dict(boxes(path.read_bytes()))[b'moov']))
    user = dict(boxes(movie[b'udta']))
    return movie[b'mvhd'], user[b'chpl'], user.get(b'meta')


def digest(p):
    return sha256(p.read_bytes()).hexdigest()


def check_copy(damaged, restored, report, expected, binary=None):
    q = report['recovery']
    old, new = qt_count(damaged), qt_count(restored)
    assert report['verified'] and 0 < old < new == len(expected)
    assert old == sum(r['retained_sample'] is not None for r in q['boundaries'])
    assert headers(damaged) == headers(restored)
    assert nero(damaged) == nero(restored)
    # Independent validation of the old-clock inverse, including uniqueness.
    hz = q['planned']['previous_hz']
    for (tick, title), row, (start, end, label) in zip(nero(damaged), q['boundaries'], expected, strict=True):
        x = int(row['chapter_tick'])
        assert tick == int(row['nero_100ns']) and title == label
        assert Fraction(x, hz) == start and Fraction(int(row['duration_ticks']), hz) == end-start
        def rounded(v):
            return (2*v*10**7 + hz)//(2*hz)
        assert rounded(x) == tick and rounded(x+1) > tick and (not x or rounded(x-1) < tick)
    assert chapters(restored) == expected
    _, layout = inspect(restored)
    # Legacy 1.47.0 scales by movie Hz. The raw chpl and QT assertions
    # above do not use this third-party interpretation of the timestamps.
    legacy = mutagen_version == (1, 47, 0)
    for c, (tick, title) in zip(MP4(restored).chapters, nero(damaged), strict=True):
        expected_start = tick/10000/layout['movie_hz'] if legacy else tick/10000000
        assert c.title == title and abs(c.start - expected_start) < 1e-8
    print('Mutagen', mutagen_version, 'legacy clock' if legacy else '100 ns ticks')
    assert layout['chapter_hz'] == q['planned']['chapter_hz']
    assert max(layout['steps']) < 2**31-1
    packets = audio(damaged)
    assert packets == audio(restored)
    n = sum(line.startswith(b'packet|') for line in packets.splitlines())
    assert report['copy_audio'] == {'status':'equal', 'packets':n} and q['expected_packets'] == n
    ff('-xerror','-i',restored,'-map','0:a','-f','null','-')
    if binary:
        out = restored.with_suffix('.native.m4b')
        result = subprocess.check_output([binary,'--recover-nero',damaged,out])
        assert json.loads(result) == report and digest(out) == digest(restored)
    print(f'QuickTime {old} -> {new}, {n} packets, {hz} -> {layout["chapter_hz"]} Hz. '
          'Nero bytes, mvhd, metadata, ffprobe, Mutagen and full decode OK.')
    return dict(source_sha256=digest(damaged), copy_sha256=digest(restored),
                quicktime_before=old, quicktime_after=new, packets=n, layout=layout,
                chapters=[[str(a),str(b),name] for a,b,name in expected])


def run(browser, folder, html, sample, opts, binary):
    errors, downloads = [], []
    page = browser.new_page(offline=True,viewport={'width':1280, 'height':800})
    page.set_default_timeout(10000)
    page.on('pageerror',lambda e: errors.append(str(e)[:160]))
    page.on('request',lambda r: errors.append(r.url[:80]) if r.url.startswith('http') else None)
    page.on('download',lambda dl: downloads.append(dl.suggested_filename))
    page.add_init_script("""{
      const urls = window.urls = new Set()
      const create=URL.createObjectURL, drop=URL.revokeObjectURL
      URL.createObjectURL=b=>{const u=create(b); urls.add(u); return u}
      URL.revokeObjectURL=u=>{urls.delete(u);drop(u)}
      const read=Blob.prototype.arrayBuffer
      Blob.prototype.arrayBuffer=function(){
        if(window.delay && window.delay===document.querySelector('#recover')?.dataset.result){
          window.delay=''
          return new Promise(resolve=>window.resumeRead=()=>resolve(read.call(this)))
        }
        return read.call(this)
      }
    }""")
    page.goto(html.as_uri())
    dlg, save = page.locator('#recover'), page.locator('#recover-save')
    def state(value):
        expect(dlg).to_have_attribute('data-result',value,timeout=90000)
        if value != 'verified':
            expect(save).to_be_hidden()
            assert save.get_attribute('href') is None
    def get(which, name):
        with page.expect_download() as dl:
            page.click('#recover-'+which)
        dst = folder/name
        dl.value.save_as(dst)
        return dst
    def close():
        page.keyboard.press('Escape')
        expect(dlg).to_be_hidden()
        page.wait_for_function('window.urls.size===0')
    def select(path, outcome):
        page.set_input_files('#recover-input',path)
        state(outcome)
    def shot(name):
        if opts.capture:
            page.screenshot(path=folder/(name+'.png'))
    shot('home')
    page.fill('#left','00:00 私人草稿')
    page.click('#try-recover')
    state('preview')
    expect(page.locator('#recover-chapters li')).to_have_count(3)
    expect(page.locator('#recover-before .kept')).to_have_count(1)
    expect(page.locator('#recover-short')).to_have_text('02:00')
    expect(page.locator('#recover-duration')).to_have_text('22:00')
    shot('preview')
    assert not downloads
    original = get('bad','input.m4b')
    assert digest(original) == digest(sample)
    proposal = json.loads(get('json','preview.json').read_text('utf8'))
    assert not proposal['verified'] and proposal['copy_audio'] is None
    page.click('#recover-confirm')
    state('verified')
    shot('checked')
    for width in [320,390,720,820,960,1024,1280]:
        page.set_viewport_size({'width':width,'height':820})
        assert dlg.evaluate('e=>e.scrollWidth<=e.clientWidth && document.documentElement.scrollWidth<=innerWidth')
        if width in [320,390]:
            shot('checked-'+str(width))
    restored = get('save','restored.m4b')
    report = json.loads(get('json','verified.json').read_text('utf8'))
    assert proposal['recovery'] == report['recovery']
    expected = [(0,600,'出发前的潮汐表'), (600,720,'礁石上的潮痕'), (720,1320,'沿岸返程')]
    assert report['copy_audio']['packets'] == 10314
    evidence = {'sample':check_copy(original,restored,report,expected,binary)}
    assert b64encode(restored.read_bytes()).decode() not in html.read_text('utf8')
    # Healthy outputs, truncated inputs and invalid evidence must not offer the old copy.
    select(restored,'failed')
    expect(page.locator('#recover-json')).to_be_hidden()
    raw = original.read_bytes()
    pos = raw.index(b'chpl')
    retained = '礁石上的潮痕'.encode()
    def patch(at, payload):
        return raw[:at]+payload+raw[at+len(payload):]
    def upload(data, outcome):
        select({'name':'local.m4b','mimeType':'audio/mp4','buffer':data},outcome)
    for data in [raw[:-12], patch(raw.index(retained,pos),'海'.encode()),
                 patch(raw.index((6000000000).to_bytes(8,'big'),pos),(6000000001).to_bytes(8,'big')),
                 patch(raw.index((7200000000).to_bytes(8,'big'),pos),(6000000000).to_bytes(8,'big'))]:
        upload(data,'failed')
        expect(page.locator('#recover-confirm')).to_be_hidden()
    # Unobserved titles have no second source. Preserve them as inert text and
    # require a human check. Deliberately change one, without a healthy oracle.
    html_title = b'<b>title</b>'
    upload(patch(raw.index('沿岸返程'.encode(),pos),html_title),'preview')
    expect(page.locator('#recover-chapters b')).to_have_count(0)
    expect(page.locator('#recover-chapters')).to_contain_text(html_title.decode())
    expect(page.locator('#recover-warning')).to_be_visible()
    assert len(downloads) == 4
    close()
    expect(page.locator('#left')).to_have_value('00:00 私人草稿')
    page.set_input_files('#media-file',original)
    page.click('#audit-alert .recovery-link')
    state('preview')
    expect(page.locator('#recover-file')).to_have_text('input.m4b')
    for stage in ['writing','checking']:
        page.evaluate("s=>{window.delay=s; window.resumeRead=null}",stage)
        page.click('#recover-confirm')
        page.wait_for_function('!!window.resumeRead')
        if stage == 'writing':
            close()
            page.click('#try-recover')
            state('preview')
        else:
            select(restored,'failed')
        page.evaluate('window.resumeRead()')
        page.wait_for_timeout(100)
        state('preview' if stage == 'writing' else 'failed')
    close()
    if opts.damaged:
        damaged = opts.damaged.resolve()
        before = digest(damaged)
        page.click('#try-recover')
        select(damaged,'preview')
        shot('recording-preview')
        page.click('#recover-confirm')
        state('verified')
        shot('recording-verified')
        recovered = get('save','recording-copy.m4b')
        result = json.loads(get('json','recording.json').read_text('utf8'))
        assert damaged.name not in json.dumps(result,ensure_ascii=False)
        assert before == digest(damaged)
        # The oracle is deliberately read only after downloading the finished copy.
        evidence['recording'] = check_copy(damaged,recovered,result,chapters(opts.oracle),binary)
        close()
    # Mutate a byte of the generated copy. It must not become downloadable.
    page.click('#try-recover')
    state('preview')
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
    page.click('#recover-confirm')
    state('failed')
    expect(dlg).to_contain_text('副本与重建计划不符')
    close()
    assert not errors and len(downloads)==(6 if opts.damaged else 4), (errors,downloads)
    page.close()
    print('Offline, revocation, tamper, title safety, cancellation and read-only editor checks passed.')
    if opts.capture:
        (folder/'evidence.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2),encoding='utf8')


if __name__ == '__main__':
    ap = ArgumentParser()
    ap.add_argument('--site',type=Path,default=ROOT/'_build/site/index.html')
    ap.add_argument('--sample',type=Path,default=ROOT/'web/sample/tide.m4b')
    ap.add_argument('--capture',type=Path,help='new directory for optional evidence')
    ap.add_argument('--native',action='store_true')
    ap.add_argument('--damaged',type=Path)
    ap.add_argument('--oracle',type=Path)
    opts = ap.parse_args()
    if bool(opts.damaged) != bool(opts.oracle):
        ap.error('supply both --damaged and --oracle')
    binary = None
    if opts.native:
        folder = ROOT/'examples/media_batch/_build/native/release/build'
        binary, = (p for p in folder.rglob('*') if p.name in ('media_batch','media_batch.exe') and p.is_file())
    if opts.capture:
        opts.capture.mkdir(parents=True,exist_ok=False)
    with TemporaryDirectory() as tmp, sync_playwright() as pw:
        browser = pw.chromium.launch(channel='chrome',headless=True)
        try:
            run(browser,opts.capture or Path(tmp),opts.site.resolve(),opts.sample,opts,binary)
        finally:
            browser.close()
