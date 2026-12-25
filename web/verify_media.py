"""Exercise the actual file:// page with the FFmpeg fixtures from verify_mp4."""
import json
import sys
from fractions import Fraction
from pathlib import Path
from tempfile import TemporaryDirectory

from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from verify_mp4 import FF, run, verify

URL = (ROOT / '_build/site/index.html').as_uri()


def drop(page, path, target='#pick-media'):
    page.set_input_files('#fixture', path)
    transfer = page.evaluate_handle("""() => {
        const dt = new DataTransfer()
        dt.items.add(document.querySelector('#fixture').files[0])
        return dt
    }""")
    for event in ('dragover', 'drop'):
        page.dispatch_event(target, event, {'dataTransfer': transfer})
    transfer.dispose()


def report(page):
    with page.expect_download() as action:
        page.click('#download')
    return json.loads(action.value.path().read_text(encoding='utf-8'))


def exercise(page, root):
    errors, requests = [], []
    page.on('pageerror', lambda err: errors.append(str(err)[:150]))
    page.on('request', lambda req: requests.append(req.resource_type))
    page.set_default_timeout(6000)
    page.goto(URL)
    page.evaluate("""() => {
        const input = document.createElement('input')
        input.type = 'file'
        input.id = 'fixture'
        input.hidden = true
        document.body.append(input)
        window.ranges = []
        const slice = File.prototype.slice
        File.prototype.arrayBuffer = () => { throw Error('whole file read') }
        File.prototype.slice = function(start,end) {
            ranges.push(end-start)
            const part = slice.call(this,start,end)
            if (window.hold) {
                window.hold = false
                part.arrayBuffer = () => new Promise(resolve => {
                    window.resume = () => resolve(Blob.prototype.arrayBuffer.call(part))
                })
            }
            return part
        }
    }""")
    toc = '00:00 Intro\n00:05 Part 2'
    status = page.locator('#media-status')
    counts = page.locator('#counts')
    tail = page.locator('.tail')
    previous = page.input_value('#right')
    # Simulate Windows providing an empty MIME type until the drop. Neither
    # editor should be singled out as the destination while hovering.
    page.set_input_files('#fixture', root/'chapter.m4b')
    transfer = page.evaluate_handle("""() => {
        const dt = new DataTransfer()
        dt.items.add(new File([document.querySelector('#fixture').files[0]], 'audio.m4b'))
        return dt
    }""")
    page.dispatch_event('#left', 'dragover', {'dataTransfer': transfer})
    assert page.locator('.editors.drag-unknown').count() == 1
    assert not page.locator('.editor.drag').count()
    page.dispatch_event('#left', 'drop', {'dataTransfer': transfer})
    transfer.dispose()
    assert not page.locator('.editors.drag-unknown').count()
    expect(status).to_contain_text('2 章')
    expect(page.locator('#chapters')).to_contain_text('开场')
    assert page.is_disabled('#run')
    for shortcut in ('Control+Enter', 'Meta+Enter'):
        page.keyboard.press(shortcut)
        assert page.is_disabled('#download') and page.is_hidden('#to-export')
        expect(page.locator('#results')).to_contain_text('请在左侧填入')
    page.fill('#left', '00:00 开场')
    assert page.is_enabled('#run'), 'first paste should enable checking immediately'
    page.fill('#left', '  ')
    assert page.is_disabled('#run')
    drop(page, root/'trim.mp4', 'body')
    expect(status).to_contain_text('00:09')
    assert page.is_disabled('#run') and page.is_disabled('#download')
    directory = root/'outline.txt'
    directory.write_text(toc, encoding='utf-8')
    # Only the media reader is forbidden to read entire files.
    page.evaluate('delete File.prototype.arrayBuffer')
    drop(page, directory, '#left')
    expect(tail).to_contain_text('末章终点与片尾一致')
    expect(counts).to_contain_text('标题和起点匹配 2')
    page.get_by_text('成片第 2 章').click()
    assert page.evaluate("document.activeElement === document.querySelector('#chapters li:last-child')")
    with page.expect_file_chooser() as chooser:
        page.click('#pick-media')
    chooser.value.set_files(root/'trim-long.mp4')
    expect(tail).to_contain_text('末章超出片尾 3 秒')
    data = report(page)
    assert data['media']['playback'] == '9/1' and data['media']['tail_delta'] == '3/1'
    assert data['media']['ff_line_unit'] == 'chapter_1_based'
    assert data['groups'][1]['candidates'][0]['ff_line'] == 2
    assert 'trim-long.mp4' not in json.dumps(data)
    page.fill('#left', '00:00 Changed\n00:05 Part 2')
    page.keyboard.press('Control+Enter')
    expect(page.locator('#results')).to_contain_text('成片中的章节标题为「Intro」')
    page.fill('#left', 'invalid')
    page.click('#run')
    assert page.is_disabled('#download')
    page.fill('#left', '00:00 Intro\n00:03 Middle\n00:04 Part 2')
    page.click('#run')
    expect(counts).to_contain_text('缺章 1')
    expect(counts).to_contain_text('偏移 1')
    expect(page.locator('#results')).to_contain_text('成片中缺少这一章')
    expect(page.locator('#results')).to_contain_text('成片晚 1 秒')
    expect(page.locator('#results')).not_to_contain_text('章节表')
    page.click('#to-export')
    assert page.is_hidden('#media-panel') and page.input_value('#length') == ''
    page.click('[data-mode=check]')
    expect(tail).to_contain_text('末章超出片尾 3 秒')
    page.click('#back-text')
    assert page.input_value('#right') == previous and page.is_disabled('#download')
    page.fill('#left', toc)
    drop(page, root/'short.mp4', '#left')
    expect(tail).to_contain_text('距片尾 3 秒')
    drop(page, root/'reordered.mp4')
    expect(tail).to_contain_text('末章终点未核对')
    assert report(page)['media']['playback'] is None
    for name, text in [('no-chapters.mp4', '未找到内嵌章节'), ('nero.m4b', '只有 Nero'),
                       ('conflict.m4b', '章节冲突'), ('subtitle.m4b', 'tx3g'),
                       ('truncated.m4b', 'MP4'), ('fragment.m4b', '分片')]:
        drop(page, root/name)
        expect(status).to_contain_text(text)
        assert page.is_disabled('#run') and page.is_disabled('#download')
        assert page.is_hidden('#to-export') and not page.locator('#chapters li,.entry').count()

    page.fill('#left', '00:00 开场\n00:01 例题#1=A;B')
    page.evaluate("""() => {
        ranges.length = 0
        File.prototype.arrayBuffer = () => { throw Error('whole media file read') }
    }""")
    drop(page, root/'co64.m4b')
    expect(counts).to_contain_text('标题和起点匹配 2')
    reads = page.evaluate('ranges.slice()')
    assert 0 < sum(reads) < 65536 and len(reads) < 32, reads
    print('Browser read', sum(reads), 'bytes in', len(reads), 'slices of', (root/'co64.m4b').stat().st_size)
    data = report(page)
    start = Fraction(data['media']['chapters'][1]['start'])
    assert Fraction(data['groups'][1]['candidates'][0]['delta_s']) == start-1
    page.select_option('#round', 'nearest')
    page.click('#run')
    assert page.evaluate('ranges') == reads

    # A real M4A with markup-like titles, and a fractional start crossing 1.5s.
    meta = root/'titles.ffmeta'
    meta.write_text(';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/10\nSTART=0\nEND=16\ntitle=<img src\\=x>\n'
                    '[CHAPTER]\nTIMEBASE=1/10\nSTART=16\nEND=30\ntitle=Next\n', encoding='utf-8')
    audio = root/('sample-'+'x'*75+'.M4A')
    run(*FF, '-i', root/'chapter.m4b', '-i', meta, '-map', '0:a', '-map_chapters', '1',
        '-c:a', 'copy', '-f', 'ipod', audio)
    page.fill('#left', '00:00 <img src=x>\n00:01 Next')
    drop(page, audio)
    expect(counts).to_contain_text('偏移 1')
    assert not page.locator('img').count()
    page.select_option('#round','floor')
    expect(counts).to_contain_text('标题和起点匹配 2')
    for width in (1280, 768, 390, 320):
        page.set_viewport_size({'width':width, 'height':800})
        assert page.evaluate("""() => document.documentElement.scrollWidth <= innerWidth &&
          document.querySelector('#chapters small').clientWidth > 0 &&
          [...document.querySelectorAll('#target, #chapters, #chapters time')].every(
          e => e.scrollWidth <= e.clientWidth && (e.tagName !== 'TIME' || e.clientHeight < 23))"""), width

    # Let a slow read resolve after a replacement, a tab switch and a clear.
    page.on('dialog', lambda dialog: dialog.accept())
    for action in ('replace', 'switch', 'clear'):
        page.evaluate('window.hold = true')
        drop(page, root/'trim-long.mp4')
        expect(status).to_contain_text('正在本地读取')
        assert page.is_disabled('#download')
        if action == 'replace':
            drop(page, root/'trim.mp4')
            expect(tail).to_contain_text('末章终点与片尾一致')
        elif action == 'switch':
            page.click('[data-mode=export]')
            page.click('[data-mode=check]')
        else:
            page.click('#clear')
        page.evaluate('window.resume()')
        page.evaluate('new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))')
        if action == 'replace':
            expect(tail).to_contain_text('末章终点与片尾一致')
            expect(page.locator('#pick-media')).to_contain_text('trim.mp4')
        elif action == 'switch':
            expect(status).to_contain_text('已停止读取')
            assert page.is_disabled('#download')
        else:
            assert page.is_hidden('#media-panel') and page.is_disabled('#download')
            assert not page.input_value('#left') and not page.input_value('#right')
    assert not errors, errors
    assert set(requests) == {'document'}, requests
    print('Passed browser media import, exact matching, tail, recovery, cancellation and isolation tests.')


if __name__ == '__main__':
    with TemporaryDirectory() as temp, sync_playwright() as pw:
        root = Path(temp)
        verify(root)
        browser = pw.chromium.launch(channel='chrome', headless=True)
        try:
            exercise(browser.new_page(), root)
        finally:
            browser.close()
