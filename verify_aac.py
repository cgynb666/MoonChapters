"""Offline JS vs FFprobe. --native also runs the prebuilt media_batch executable."""
from argparse import ArgumentParser
from fractions import Fraction
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from time import perf_counter

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent
LIB = ROOT / '_build/js/release/build/probe_js/probe_js.js'
NATIVE = ROOT / 'examples/media_batch/_build/native/release/build'


def ff(*args):
    subprocess.run(['ffmpeg', '-nostdin', '-v', 'error', *args], check=True)


def packets(path):
    fields = 'packet=pts,dts,duration,size,data_hash:stream=codec_name,time_base,extradata_hash'
    data = subprocess.check_output([
        'ffprobe', '-v', 'error', '-select_streams', 'a', '-show_packets',
        '-show_streams', '-show_entries', fields, '-show_data_hash', 'sha256',
        '-of', 'compact', path])
    assert data.count(b'stream|') == 1 and b'extradata_hash=SHA256:' in data
    assert data.count(b'packet|') > 1
    return data


def native(binary, a, b, expected, tmp):
    cmd = [binary, '--verify-aac', a, b]
    rss = tmp / 'rss'
    if Path('/usr/bin/time').exists():
        cmd = ['/usr/bin/time', '-f', '%M', '-o', rss, *cmd]
    t = perf_counter()
    run = subprocess.run(cmd, capture_output=True)
    ms = round(1000 * (perf_counter() - t))
    assert run.returncode == ['equal', 'different', 'unverifiable'].index(expected['status']), run.stderr
    assert json.loads(run.stdout) == expected, (run.stdout, expected)
    return dict(ms=ms, peak_rss_KiB=int(rss.read_text().splitlines()[-1]) if rss.exists() else None)


# An actual File.slice reader. Poison the host buffer after every feed to test
# ownership. JS heap observations are samples, not process RSS or a memory cap.
BROWSER = """async (input, source) => {
  const url = URL.createObjectURL(new Blob([source], {type:'text/javascript'}))
  const {open_aac} = await import(url)
  URL.revokeObjectURL(url)
  const files = input.files
  const now = performance.now()
  const next = open_aac(files[0].size,files[1].size)
  let q = JSON.parse(next(-1,-1,new Uint8Array()))
  let bytes = 0, reads = 0, max = 0, heap = 0
  while (!q.status) {
    const {side,offset,length} = q
    if (offset < 0 || length <= 0 || length > 33554432 || offset+length > files[side].size)
      throw Error('bad range')
    const data = new Uint8Array(await files[side].slice(offset,offset+length).arrayBuffer())
    q = JSON.parse(next(side,offset,data))
    data.fill(0)
    bytes += length
    max = Math.max(max,length)
    heap = Math.max(heap,performance.memory?.usedJSHeapSize || 0)
    if (++reads > 100000) throw Error('unexpected request count')
  }
  return {result:q, bytes, reads, max, sampled_heap:heap, ms:Math.round(performance.now()-now)}
}"""


def fixtures(t, large):
    def tone(hz, seconds=4):
        path = t / f'aac-{hz}-{seconds}.m4b'
        ff('-f', 'lavfi', '-i', f'sine=f={hz}:r=22050:d={seconds}', '-c:a', 'aac', path)
        return path

    a, b = tone(440), tone(880)
    cover = t / 'cover.jpg'
    ff('-f', 'lavfi', '-i', 'color=gray:s=64x64', '-frames:v', '1', '-update', '1', cover)
    tagged = t / '新封面.m4b'
    ff('-i', a, '-i', cover, '-map', '0:a', '-map', '1:v', '-c', 'copy',
       '-metadata', 'title=new', '-disposition:v:0', 'attached_pic', '-movflags', '+faststart', tagged)
    yield 'cover and faststart', a, tagged, 'equal'
    yield 'same duration, different signal', a, b, 'different'
    recoded = t / 'recoded.m4b'
    # Decoders can expose the final AAC frame's padding. Keep the exact
    # original sample count so this tests encoding changes, not a longer edit.
    ff('-i', a, '-af', 'atrim=end_sample=88200', '-c:a', 'aac', '-b:a', '32k',
       '-movie_timescale', '22050', recoded)
    yield 'recoded', a, recoded, 'different'
    # Independent packet locations. Mutate a byte in the last packet, and
    # interchange two different equal-length packets in the middle.
    d = json.loads(subprocess.check_output(['ffprobe', '-v', 'error', '-select_streams', 'a',
        '-show_packets', '-show_entries', 'packet=pos,size,pts:stream=time_base', '-of', 'json', a]))
    pk = d['packets']
    raw = a.read_bytes()
    def span(p):
        return slice(int(p['pos']), int(p['pos']) + int(p['size']))
    i,j = next((i,j) for i in range(10,len(pk)-1) for j in range(i+1,len(pk)-1)
               if pk[i]['size']==pk[j]['size'] and raw[span(pk[i])]!=raw[span(pk[j])])
    for name,index in [('swap',i),('last',len(pk)-1)]:
        changed = bytearray(raw)
        if name=='swap':
            changed[span(pk[i])],changed[span(pk[j])] = raw[span(pk[j])],raw[span(pk[i])]
        else:
            changed[span(pk[-1]).stop-1] ^= 1
        output = t / (name+'.m4b')
        output.write_bytes(changed)
        instant = pk[index]['pts'] * Fraction(d['streams'][0]['time_base'])
        yield name, a, output, ('payload',index+1,instant)
    short = t / 'short.m4b'
    short.write_bytes(raw[:-2])
    yield 'truncated', a, short, 'unverifiable'
    yield 'video', a, ROOT/'web/sample/moon.mp4', 'unverifiable'
    if large:
        long = tone(440,1300)
        copy = t/'long-tagged.m4b'
        ff('-i',long,'-c','copy','-metadata','title=updated','-movflags','+faststart',copy)
        yield '1300 seconds', long, copy, 'equal'


def main():
    ap = ArgumentParser()
    ap.add_argument('--native', action='store_true')
    ap.add_argument('--large', action='store_true')
    ap.add_argument('--pair', nargs=2, type=Path, action='append', default=[])
    ap.add_argument('--json', type=Path)
    args = ap.parse_args()
    binary = next(p for p in NATIVE.rglob('*') if p.name in ('media_batch','media_batch.exe') and p.is_file()) if args.native else None
    with TemporaryDirectory() as tmp, sync_playwright() as pw:
        t = Path(tmp)
        browser = pw.chromium.launch(channel='chrome',headless=True,args=['--enable-precise-memory-info'])
        results = []
        def verify(name,a,b,expected):
            context = browser.new_context(offline=True)
            page = context.new_page()
            page.set_content('<input type="file" multiple>')
            field = page.locator('input')
            field.set_input_files([a,b])
            record = field.evaluate(BROWSER,LIB.read_text(encoding='utf8'))
            context.close()
            actual = record['result']
            if isinstance(expected,tuple):
                assert (actual['reason'],actual['packet'],Fraction(actual['time_s'])) == expected, actual
                expected = 'different'
            assert actual['status']==expected,(name,actual)
            if expected!='unverifiable':
                left,right = packets(a),packets(b)
                assert (left==right)==(expected=='equal'),name
                if expected=='equal':
                    assert actual['packets']==left.count(b'packet|')
            if binary:
                record['native'] = native(binary,a,b,actual,t)
            record.update(case=name,inputs=[a.stat().st_size,b.stat().st_size])
            print(json.dumps(record,ensure_ascii=False),flush=True)
            results.append(record)
        for case in fixtures(t,args.large):
            verify(*case)
        for i,(a,b) in enumerate(args.pair):
            verify(f'local pair {i+1}',a.resolve(),b.resolve(),'equal')
        browser.close()
        if args.json:
            args.json.write_text(json.dumps(results,ensure_ascii=False,indent=2),encoding='utf8')


if __name__=='__main__':
    main()
