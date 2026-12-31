"""Opt-in, slower end-to-end characterization of FFmpeg 9.0.1 long chapter loss.

This is an experiment with one muxer and synthetic silence, not a compatibility
rate. A newer muxer may prevent the defect. In that case report the unobserved
precondition rather than presenting an intact input as a successful repair.
"""
from argparse import ArgumentParser
from itertools import accumulate, product
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from playwright.sync_api import sync_playwright, expect
from verify_long import ROOT, audio, chapters, ff
from verify_recovery import headers, qt_count


def make_fixture(folder, name, ends, fast):
    toc = folder/'chapters.txt'
    out = folder/(name+'.m4b')
    truth = [(a,b,f'Part {i+1}') for i,(a,b) in enumerate(zip(ends,ends[1:]))]
    toc.write_text(';FFMETADATA1\n'+''.join(
        f'[CHAPTER]\nTIMEBASE=1/1\nSTART={a}\nEND={b}\ntitle={t}\n'
        for a,b,t in truth),encoding='utf8')
    flags = ['-movflags','+faststart'] if fast else []
    result = subprocess.run(['ffmpeg','-nostdin','-v','error','-f','lavfi','-i',
        f'anullsrc=r=8000:cl=mono:d={ends[-1]}','-i',toc,'-map','0:a',
        '-map_chapters','1','-c:a','aac','-b:a','32k','-movie_timescale','4410000',
        *flags,out],capture_output=True)
    if result.returncode:
        raise RuntimeError(result.stderr.decode(errors='replace')[-400:])
    return out, truth


def run(browser, folder, site):
    page = browser.new_page(offline=True)
    errors = []
    page.on('pageerror',lambda e: errors.append(str(e)[:120]))
    page.on('request',lambda r: errors.append(r.url[:80]) if r.url.startswith('http') else None)
    page.goto(site.as_uri())
    page.click('#try-recover')
    dialog = page.locator('#recover')
    expect(dialog).to_have_attribute('data-result','preview')
    def select(file, outcome):
        page.set_input_files('#recover-input',file)
        expect(dialog).to_have_attribute('data-result',outcome)
        assert page.locator('#recover-save').get_attribute('href') is None
    rows = []
    for length in range(2,7):
        for pattern in product('SL',repeat=length):
            mask = ''.join(pattern)
            if 'L' not in mask or 'S' not in mask:
                continue
            spans = [500+i*11 if c=='L' else 19+i*3 for i,c in enumerate(mask)]
            ends = list(accumulate(spans,initial=0))
            bad, truth = make_fixture(folder,mask,ends,mask.startswith('L'))
            if qt_count(bad) != mask.count('S'):
                raise RuntimeError(f'{mask}: local muxer did not reproduce this loss pattern')
            select(bad,'preview')
            page.click('#recover-confirm')
            expect(dialog).to_have_attribute('data-result','verified')
            with page.expect_download() as dl:
                page.click('#recover-save')
            fixed = folder/(mask+'-fixed.m4b')
            dl.value.save_as(fixed)
            assert qt_count(fixed)==length and chapters(fixed)==truth, mask
            assert headers(bad)==headers(fixed), mask
            packets = audio(bad)
            assert packets==audio(fixed), mask
            ff('-xerror','-i',fixed,'-map','0:a','-f','null','-')
            rows.append(dict(pattern=mask,expected_seconds=ends,packets=packets.count(b'packet|')))
        print('Checked lengths through',length,'cases:',len(rows),flush=True)
    # Same string of long/short labels, different durations and edit list.
    # This particular file has a declared presentation longer than its media.
    conflict, _ = make_fixture(folder,'conflict',[0,600,602,606,1206,1208],False)
    select(conflict,'failed')
    expect(page.locator('#recover-confirm')).to_be_hidden()
    assert not errors and len(rows)==114, errors
    return rows


if __name__ == '__main__':
    ap = ArgumentParser()
    ap.add_argument('--site',type=Path,default=ROOT/'_build/site/index.html')
    ap.add_argument('--report',type=Path,help='optional new output JSON file')
    args = ap.parse_args()
    version = subprocess.check_output(['ffmpeg','-version']).splitlines()[0].decode()
    print(version)
    with TemporaryDirectory() as tmp, sync_playwright() as pw:
        browser = pw.chromium.launch(channel='chrome',headless=True)
        try:
            rows = run(browser,Path(tmp),args.site.resolve())
        finally:
            browser.close()
    summary = dict(cases=len(rows),packets=sum(r['packets'] for r in rows),
                   recovered=sum(r['pattern'].count('L') for r in rows),conflict_rejected=True)
    print(summary)
    if args.report:
        with args.report.open('x',encoding='utf8') as f:
            json.dump(dict(ffmpeg=version,summary=summary,rows=rows),f,indent=2)
