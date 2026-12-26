"""Exercise the actual file:// page with the FFmpeg fixtures from verify_mp4."""
import json
import sys
from fractions import Fraction
from pathlib import Path
from tempfile import TemporaryDirectory

from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from verify_mp4 import FF, number, probe, rewrite, run, verify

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


def audit_cases(page, root):
    """Different title views, shifted Nero, strict vs diagnostic recovery."""
    status = page.locator('#media-status')
    rows = page.locator('#audit-rows')
    panel = page.locator('#audit')
    raw = (root/'chapter.m4b').read_bytes()
    title = '例题#1=A;B'.encode()
    assert raw.count(title) == 2 and raw.index(b'mdat') < raw.index(b'chpl')
    q = raw.index(title)
    n = raw.index(title, raw.index(b'chpl'))
    replacement = '习题#1=A;B'.encode()

    def download():
        reads = page.evaluate('ranges.slice()')
        with page.expect_download() as action:
            page.click('#audit-save')
        assert action.value.suggested_filename == 'moonchapters-audit.json'
        assert page.evaluate('ranges') == reads
        return json.loads(action.value.path().read_text(encoding='utf-8'))

    for name, pos, data in [('qt-title', q, replacement), ('nero-title', n, replacement),
                            ('nero-late', n-9, number(20000000, 8))]:
        file = root/(name+'.m4b')
        file.write_bytes(raw[:pos]+data+raw[pos+len(data):])
        drop(page, file)
        expect(status).to_contain_text('章节冲突')
        assert panel.evaluate('el => el.open')
        expect(rows).to_contain_text('QuickTime 第 2 章')
        expect(rows).to_contain_text('Nero 第 2 章')
        assert page.is_disabled('#run') and page.is_hidden('#copy-draft')
        result = download()
        assert file.name not in json.dumps(result)
        assert result['source'] == 'conflict' and result['pairing_error'] is None
        a, b = result['quicktime'][1], result['nero'][1]
        p = result['pairs'][1]
        assert p['quicktime'] == p['nero'] == 2 and p['group'] is None
        assert b['end'] is None and b['scale'] == '1/10000000'
        assert Fraction(p['delta_s']) == Fraction(b['start'])-Fraction(a['start'])
        if name == 'nero-late':
            assert not p['title_differs'] and p['timing'] == 'shifted'
            expect(rows).to_contain_text('Nero 晚')
        else:
            assert p['title_differs']
            assert a['title'].startswith('习题' if pos == q else '例题')
            assert b['title'].startswith('习题' if pos == n else '例题')
            expect(rows).to_contain_text('标题不同')
        for width in (1280, 390, 320):
            page.set_viewport_size({'width':width, 'height':800})
            assert page.evaluate("""() => document.documentElement.scrollWidth <= innerWidth &&
              [...document.querySelectorAll('#audit, .audit-line')].every(e=>e.scrollWidth<=e.clientWidth)""")
    page.set_viewport_size({'width':1280,'height':800})
    # Make a zero step in the chapter stts without changing the track duration.
    def zero_step(kind, body):
        if kind == b'stts' and int.from_bytes(body[4:8], 'big') == 2 and (
                body[8:12] == body[16:20] == number(1)):
            total = int.from_bytes(body[12:16], 'big') + int.from_bytes(body[20:24], 'big')
            return kind, body[:12]+number(0)+number(1)+number(total)
        return kind, body

    zero = root/'zero-step.m4b'
    zero.write_bytes(rewrite(raw, zero_step))
    assert '时间表无效' in probe(zero)['error']
    drop(page, zero)
    expect(rows).to_contain_text('时长为零')
    report = download()
    assert report['zero_qt'] == [1] and report['quicktime'][1]['title'] == title.decode()
    assert report['source'] == 'conflict' and page.is_disabled('#run')
    assert page.is_hidden('#copy-draft') and not page.input_value('#draft-preview')
    page.click('[data-mode=export]')
    assert panel.is_hidden() and not rows.text_content()
    page.click('[data-mode=check]')
    expect(rows).to_contain_text('时长为零')
    drop(page, root/'offset.m4b')
    expect(status).to_contain_text('越界')
    assert panel.is_hidden() and not rows.text_content()
    drop(page, root/'nero.m4b')
    expect(status).to_contain_text('只有 Nero')
    assert download()['source'] == 'nero-only'
    drop(page, root/'short.mp4')
    expect(status).to_contain_text('2 章')
    page.click('#audit summary')
    single = download()
    assert single['source'] == 'qt-only' and single['nero'] is None and not single['pairs']
    page.click('#back-text')
    assert panel.is_hidden() and not rows.text_content()
    print('Passed source-specific audit, precision, recovery, reset and narrow layout checks.')


def draft_cases(page, root):
    """Use real chapter tracks and a private mock clipboard, even on file://."""
    page.evaluate("""() => {
        Object.defineProperty(navigator, 'clipboard', {value: {
            async writeText(text) {
                if (window.deny) throw Error('denied')
                if (window.delay) await new Promise(resolve => {window.finishCopy = resolve})
                window.copied = text
            }
        }})
    }""")
    preview = page.locator('#draft-preview')
    copy = page.locator('#copy-draft')
    note = page.locator('#draft-note')
    original = page.input_value('#left')
    reads = page.evaluate('ranges.slice()')
    text = '00:00 开场\n00:01 例题#1=A;B'
    expect(page.locator('#results')).to_contain_text('尚未与独立目录核对')
    page.click('#toggle-draft')
    expect(preview).to_have_value(text)
    copy.click()
    expect(copy).to_have_text('已复制草稿')
    assert page.evaluate('window.copied') == text
    page.evaluate('window.deny=true')
    copy.click()
    expect(note).to_contain_text('已选中草稿')
    assert preview.evaluate('e => e.selectionStart===0 && e.selectionEnd===e.value.length')
    assert page.input_value('#left') == original and page.is_disabled('#download')
    assert page.evaluate('ranges') == reads

    # A late write must not report success on a different file.
    page.evaluate('window.deny=false; window.delay=true')
    copy.click()
    page.wait_for_function('Boolean(window.finishCopy)')
    drop(page, root/'no-chapters.mp4')
    expect(page.locator('#media-status')).to_contain_text('未找到内嵌章节')
    page.evaluate('window.finishCopy(); window.delay=false')
    assert copy.is_hidden() and preview.input_value() == ''
    expect(copy).to_have_text('复制目录草稿')

    # Each of the rounding rules can cause a collision the other avoids.
    for bad, starts in [('floor', [0, 101, 109]), ('nearest', [0, 96, 104])]:
        meta = root/'draft.ffmeta'
        blocks = [f'[CHAPTER]\nTIMEBASE=1/10\nSTART={a}\nEND={b}\ntitle=Chapter {i:02}\n'
                  for i, (a, b) in enumerate(zip(starts, starts[1:]+[150]), 1)]
        meta.write_text(';FFMETADATA1\n'+''.join(blocks), encoding='utf-8')
        video = root/(bad+'.mp4')
        run(*FF, '-i', root/'no-chapters.mp4', '-i', meta, '-map', '0:v',
            '-map_chapters', '1', '-c:v', 'copy', '-movflags', '+disable_chpl', video)
        good = 'nearest' if bad == 'floor' else 'floor'
        page.select_option('#round', good)
        drop(page, video)
        expect(note).to_contain_text('仅有编号')
        reads = page.evaluate('ranges.slice()')
        page.click('#toggle-draft')
        assert preview.input_value().startswith('00:00 Chapter 01\n')
        page.select_option('#round', bad)
        expect(note).to_contain_text('第 2、3 章')
        assert copy.is_disabled() and preview.is_hidden() and preview.input_value() == ''
        assert page.locator('#chapters li:visible').count() == 3
        page.select_option('#round', good)
        assert copy.is_enabled() and page.evaluate('ranges') == reads
    # Preserve sample size, changing only the separator inside a real text sample.
    multiline = root/'multiline.mp4'
    multiline.write_bytes(video.read_bytes().replace(b'Chapter 02', b'Chapter\n02'))
    drop(page, multiline)
    expect(note).to_contain_text('第 2 章标题含换行')
    assert copy.is_disabled() and preview.input_value() == ''
    drop(page, root/'chapter.m4b')
    expect(page.locator('#media-status')).to_contain_text('2 章')
    assert copy.is_enabled() and preview.is_hidden()


def compare_cases(page, root):
    page.click('[data-mode=diff]')
    save = page.locator('#diff-download')
    notes = page.locator('#diff-notes')
    groups = page.locator('#diff-groups')
    a = root/'chapter.m4b'
    b = root/'both-renamed.m4b'
    b.write_bytes(a.read_bytes().replace('例题'.encode(), '习题'.encode()))

    def result():
        expect(save).to_be_enabled()
        reads = page.evaluate('ranges.slice()')
        with page.expect_download() as action:
            save.click()
        assert action.value.suggested_filename == 'moonchapters-diff.json'
        raw = action.value.path().read_text(encoding='utf8')
        assert '.m4b' not in raw and page.evaluate('ranges') == reads
        return json.loads(raw)

    # Drag both at once. A consistent new file still contains a changed title.
    page.eval_on_selector('#fixture', 'e => e.multiple=true')
    page.set_input_files('#fixture', [a, b])
    dt = page.evaluate_handle("""() => {
        const dt = new DataTransfer()
        for (const f of document.querySelector('#fixture').files) dt.items.add(f)
        return dt
    }""")
    page.dispatch_event('body','drop',{'dataTransfer':dt})
    dt.dispose()
    r = result()
    assert r['original']['source'] == r['processed']['source'] == 'both'
    assert r['changed'] and not r['needs_review']
    assert len(r['tables']) == 2 and all(t['pairs'][1]['title_differs'] for t in r['tables'])
    expect(groups).to_contain_text('成片第 2 章')
    for width in (1280, 961, 768, 721, 390, 320):
        page.set_viewport_size({'width':width, 'height':800})
        assert page.evaluate("""() => document.documentElement.scrollWidth <= innerWidth &&
            [...document.querySelectorAll('#diff .audit-line, .diff-pick, nav')].every(
              e=>e.scrollWidth<=e.clientWidth+1)"""), width

    page.set_input_files('[data-side="1"] input',root/'nero-late.m4b')
    r = result()
    assert r['needs_review'] and r['processed']['source']=='conflict'
    delta = Fraction(r['tables'][1]['pairs'][1]['delta_s'])
    assert delta > 0 and r['tables'][0]['pairs'][1]['timing']=='exact'
    reads = page.evaluate('ranges.slice()')
    page.click('#diff-swap')
    assert Fraction(result()['tables'][1]['pairs'][1]['delta_s']) == -delta
    assert page.evaluate('ranges') == reads
    page.click('#diff-swap')
    target = '[data-side="1"] .diff-pick'
    drop(page,root/'zero-step.m4b',target)
    assert result()['processed']['zero_qt']==[1]
    drop(page,root/'no-chapters.mp4',target)
    assert result()['tables']==[]
    expect(notes).to_contain_text('没有可对照的章节')
    drop(page,root/'truncated.m4b',target)
    expect(notes).to_contain_text('读取失败')
    expect(save).to_be_disabled()
    expect(groups).to_be_empty()
    for action in ('replace','switch','clear'):
        page.evaluate('window.hold=true')
        drop(page,b,target)
        expect(save).to_be_disabled()
        expect(notes).to_contain_text('正在读取')
        if action=='replace':
            drop(page,a,target)
            assert not result()['changed']
        elif action=='switch':
            page.click('[data-mode=check]')
            page.click('[data-mode=diff]')
        else:
            page.click('#diff-clear')
        page.evaluate('window.resume()')
        page.evaluate('new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))')
        if action=='replace':
            assert not result()['changed']
        else:
            expect(save).to_be_disabled()
            expect(groups).to_be_empty()
    # QuickTime only, to avoid the 255-entry Nero cap. Even when the
    # candidate budget runs out, we know the two counts without matching.
    for i, count in enumerate((150, 300)):
        meta = root/'many.ffmeta'
        step = 15000 // count
        meta.write_text(';FFMETADATA1\n'+''.join(
            f'[CHAPTER]\nTIMEBASE=1/1000\nSTART={j*step}\nEND={(j+1)*step}\ntitle=A\n'
            for j in range(count)), encoding='utf8')
        video = root/f'many-{count}.mp4'
        run(*FF, '-i',root/'no-chapters.mp4','-i',meta,'-map','0:v','-c','copy',
            '-map_chapters','1','-movflags','+disable_chpl',video)
        page.set_input_files(f'[data-side="{i}"] input',video)
    r = result()
    assert r['changed'] and r['needs_review'] and not r['sources_changed']
    table, = r['tables']
    assert table['pairing_error'] and not table['pairs']
    expect(groups).to_contain_text('原件 150 章，成片 300 章')
    expect(notes).to_contain_text('发现变化')
    expect(notes).to_contain_text('需要复核')
    print('Passed dual drop, two-source diff, swap, cancellation, narrow layout and JSON tests.')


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
    draft_cases(page, root)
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
    page.click('#toggle-draft')
    assert page.is_visible('#draft-preview')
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
    assert page.input_value('#draft-preview') == ''
    page.click('[data-mode=check]')
    expect(tail).to_contain_text('末章超出片尾 3 秒')
    page.click('#back-text')
    assert page.input_value('#draft-preview') == ''
    assert page.input_value('#right') == previous and page.is_disabled('#download')
    page.fill('#left', toc)
    drop(page, root/'short.mp4', '#left')
    expect(tail).to_contain_text('距片尾 3 秒')
    drop(page, root/'reordered.mp4')
    assert report(page)['media']['playback']=='10/1'
    drop(page, root/'uncertain.mp4')
    expect(tail).to_contain_text('末章终点未核对')
    assert report(page)['media']['playback'] is None
    page.click('#audit summary')
    expect(page.locator('#audit-scope')).to_contain_text('未核对片尾')
    with page.expect_download() as action:
        page.click('#audit-save')
    audit = json.loads(action.value.path().read_text(encoding='utf-8'))
    assert {t['kind'] for t in audit['track_times']} == {'soun', 'vide'}
    assert audit['playback'] is None and any(t['duration'] is None for t in audit['track_times'])
    for name, text in [('no-chapters.mp4', '未找到内嵌章节'), ('nero.m4b', '只有 Nero'),
                       ('conflict.m4b', '章节冲突'), ('subtitle.m4b', 'tx3g'),
                       ('truncated.m4b', 'MP4'), ('fragment.m4b', '分片')]:
        drop(page, root/name)
        expect(status).to_contain_text(text)
        assert page.is_hidden('#copy-draft') and page.input_value('#draft-preview') == ''
        assert page.is_disabled('#run') and page.is_disabled('#download')
        assert page.is_hidden('#to-export') and not page.locator('#chapters li,.entry').count()

    audit_cases(page, root)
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
    reads = page.evaluate('ranges.slice()')
    page.click('#toggle-draft')
    assert page.input_value('#draft-preview') == '00:00 <img src=x>\n00:02 Next'
    assert not page.locator('img').count()
    page.select_option('#round','floor')
    expect(counts).to_contain_text('标题和起点匹配 2')
    page.click('#copy-draft')
    expect(page.locator('#copy-draft')).to_have_text('已复制草稿')
    assert page.evaluate('window.copied') == '00:00 <img src=x>\n00:01 Next'
    assert page.evaluate('ranges') == reads
    assert report(page)['media']['chapters'][0]['title'] == '<img src=x>'
    page.click('#toggle-draft')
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
        assert page.is_hidden('#copy-draft') and page.input_value('#draft-preview') == ''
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
    compare_cases(page, root)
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
