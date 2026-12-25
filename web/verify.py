"""Browser regression checks for the actual one-file build. Requires Chrome and Playwright."""
import json
import sys
from pathlib import Path
from playwright.sync_api import sync_playwright, expect

ROOT = Path(__file__).resolve().parents[1]
URL = sys.argv[1] if len(sys.argv) > 1 else (ROOT / '_build/site/index.html').as_uri()


def sample(name):
    return (ROOT / 'examples' / name).read_text(encoding='utf-8')


def downloaded(page):
    with page.expect_download() as action:
        page.click('#download')
    return action.value.path().read_text(encoding='utf-8')


def check_report_actions(page, width, mode):
    bar = page.locator('#report .bar')
    right, gap = bar.evaluate("""el => {
        const style = getComputedStyle(el)
        return [el.getBoundingClientRect().right - parseFloat(style.paddingRight),
                parseFloat(style.columnGap)]
    }""")
    download = page.locator('#download').bounding_box()
    assert abs(download['x'] + download['width'] - right) < 1, (width, mode, download)
    export = page.locator('#to-export').bounding_box()
    if mode == 'check':
        assert export and abs(export['y'] - download['y']) < 1, (width, export, download)
        actual = download['x'] - export['x'] - export['width']
        assert abs(actual - gap) < 1, (width, actual, gap)
    else:
        assert export is None, (width, mode)


def exercise(page):
    errors, requests = [], []
    page.on('pageerror', lambda err: errors.append(str(err)[:120]))
    page.on('request', lambda req: requests.append(req.resource_type))
    page.goto(URL, wait_until='load', timeout=45000)
    page.set_default_timeout(5000)
    left, right = page.locator('#left'), page.locator('#right')
    expect(page.locator('#results')).to_contain_text('章节表晚 5 秒')
    expect(page.locator('#results')).to_contain_text('章节表中缺少这一章')
    report = json.loads(downloaded(page))
    assert report['missing'] == [{'line': 3, 'title': '练习'}]
    assert report['groups'][1]['candidates'][0]['delta_s'] == '2/5'
    page.locator('.jump button').first.click()
    assert left.evaluate('e=>e.value.slice(e.selectionStart,e.selectionEnd)') == '02:00 练习'
    page.click('[data-preset="1"]')
    assert len(page.locator('.entry .ambiguous').all()) == 2
    page.click('[data-preset="2"]')
    expect(page.locator('#counts')).to_have_text('正常 4')
    page.click('#guide')
    expect(page.locator('dialog')).to_be_visible()
    page.keyboard.press('Escape')
    page.click('#clear')
    assert not left.input_value() and not right.input_value()
    assert page.is_disabled('#download')
    page.click('#run')
    expect(page.locator('#message')).to_contain_text('目录为空')
    for selector, name in [('left', '课程目录.txt'), ('right', '发布前章节表.ffmeta')]:
        with page.expect_file_chooser() as chooser:
            page.click('[data-import='+selector+']')
        chooser.value.set_files(ROOT / 'examples' / name)
        expect(page.locator('#'+selector)).to_have_value(sample(name))
    right.fill(right.input_value().replace('60400', '60600'))
    page.keyboard.press('Control+Enter')
    expect(page.locator('#counts')).to_contain_text('偏移 1')
    page.select_option('#round', 'nearest')
    expect(page.locator('#counts')).to_contain_text('偏移 2')
    with page.expect_file_chooser() as chooser:
        page.click('[data-import=left]')
    chooser.value.set_files({'name':'bad.txt', 'mimeType':'text/plain', 'buffer':b'\xff'})
    expect(page.locator('#message')).to_contain_text('未导入')
    assert left.input_value() == sample('课程目录.txt')
    untrusted = '00:00 <img src=x onerror=alert(1)>'
    left.fill(untrusted)
    page.click('#run')
    expect(page.locator('#results')).to_contain_text('<img src=x')
    assert not page.locator('img').count()
    page.click('[data-mode=export]')
    assert right.get_attribute('readonly') is not None
    assert downloaded(page).count('[CHAPTER]') == 4
    left.fill('00:00 介绍\n00:15 结语')
    assert page.input_value('#length') == '', '目录仍在沿用示例时长'
    page.click('#run')
    assert page.is_disabled('#download') and not right.input_value()
    page.fill('#length','00:30')
    left.fill('00:00 引言\n00:15 结语')
    assert page.input_value('#length') == '00:30'
    page.click('#run')
    assert 'END=30\n' in downloaded(page)
    page.once('dialog', lambda dialog: dialog.accept())
    page.click('#reset')
    page.fill('#length','180')
    assert not right.input_value() and page.is_disabled('#download')
    page.click('#run')
    expect(page.locator('#message')).to_contain_text('晚于起点')
    page.fill('#length','230')
    page.click('#run')
    assert 'END=230' in downloaded(page)
    page.click('[data-source=cue]')
    assert downloaded(page).strip() == sample('预期.ffmeta').strip()
    left.fill(sample('两段课程.cue').replace('课程','章节') + '\n')
    assert page.input_value('#length') == '', 'CUE 仍在沿用示例帧数'
    page.fill('#length','76,')
    page.click('#run')
    expect(page.locator('#message')).to_contain_text('第 2 个 FILE')
    assert page.is_disabled('#download')
    left.fill(sample('两段课程.cue'))
    page.fill('#length','76， 149')
    page.click('#run')
    assert right.input_value().strip() == sample('预期.ffmeta').strip()
    with page.expect_file_chooser() as chooser:
        page.click('[data-import=left]')
    chooser.value.set_files(ROOT / 'examples' / '两段课程.cue')
    expect(page.locator('#length')).to_have_value('')
    assert not right.input_value() and page.is_disabled('#download')
    page.click('[data-mode=check]')
    assert left.input_value() == untrusted
    left.fill('01:00 A\n02:00 B')
    assert page.is_hidden('#to-export')
    right.fill(';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1\nSTART=10\nEND=70\ntitle=A\n[CHAPTER]\nTIMEBASE=1/1\nSTART=70\nEND=90\ntitle=B')
    page.click('#run')
    expect(page.locator('#results')).to_contain_text('连续 2 章均提前 50 秒')
    assert json.loads(downloaded(page))['shift_runs'][0]['delta_s'] == '-50'
    page.once('dialog',lambda dialog: dialog.dismiss())
    page.click('#to-export')
    assert page.is_visible('#to-export')
    page.click('[data-mode=export]')
    page.click('[data-source=toc]')
    assert page.input_value('#length') == '230'
    page.click('[data-mode=check]')
    page.on('dialog',lambda dialog: dialog.accept())
    page.click('#to-export')
    assert left.input_value() == '01:00 A\n02:00 B'
    assert page.input_value('#length') == '' and not right.input_value()
    assert page.is_disabled('#download') and page.is_hidden('#to-export')
    page.click('[data-mode=check]')
    page.click('#reset')
    for width in (1280, 1440, 1024, 768, 721, 720, 390, 375, 320):
        page.set_viewport_size({'width':width, 'height':850})
        for mode in ('export','check'):
            page.click('[data-mode='+mode+']')
            assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), (width,mode)
            check_report_actions(page, width, mode)
    assert not errors, errors
    assert set(requests) == {'document'}, requests
    print('Passed browser checks for reports, line links, imports, errors, exports, layout and network isolation.')


with sync_playwright() as pw:
    browser = pw.chromium.launch(channel='chrome', headless=True)
    exercise(browser.new_page())
    browser.close()
