import { setupSample } from './sample.mjs'
import { setupRecovery } from './recovery.mjs'
import { setupListening } from './listening.mjs'
import { createRepair, rebuildCopy, checkAudio, audioDifference } from './repair.mjs'
import { createDiff } from './diff.mjs'
import { check_json, export_json, open_audit_media, inspect_file, compare_files, open_aac, open_repair, open_rebuild, open_toc, open_nero_recovery } from './core.js'
import { feedRanges, readMedia, clock, tailNote } from './media.mjs'
const fixtures = /*fixtures*/null
const $ = selector => document.querySelector(selector)
const all = selector => document.querySelectorAll(selector)
const icons = {
  media:'M3 5h13v14H3zM16 10l5-3v10l-5-3',
  compare:'M5 3h5v18H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2ZM14 3h5a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2h-5Z',
  convert:'M3 7h17l-4-4M21 17H4l4 4',
  book:'M12 6Q8 3 2 5v14q6-2 10 1 4-3 10-1V5q-6-2-10 1v14',
  arrow:'M5 19 19 5M6 5h13v13',
  layers:'m12 3 10 5-10 5L2 8Zm-10 9 10 5 10-5M2 16l10 5 10-5',
  reset:'M3 4v6h6M3 10a9 9 0 1 1 2 8',
  trash:'M3 6h18M9 6V3h6v3M5 6l1 15h12l1-15M10 10v7m4-7v7',
  text:'M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8Zm0 0v6h6M8 12h8m-8 4h6',
  code:'m7 7-5 5 5 5m10-10 5 5-5 5M14 4l-4 16',
  upload:'M4 15v5h16v-5M12 15V3m-5 5 5-5 5 5',
  download:'M4 15v5h16v-5M12 3v12m-5-5 5 5 5-5',
  shield:'m12 2 8 3v6q0 7-8 11-8-4-8-11V5Zm-4 9 3 3 5-5',
  play:'M6 4v16l14-8Z',
  list:'M3 5l2 2 3-4m4 3h9M3 12l2 2 3-4m4 3h9M3 19l2 2 3-4m4 3h9',
  copy:'M9 9h12v12H9zM6 15H3V3h12v3',
  x:'M5 5l14 14M5 19 19 5',
  github:'M12 .6a11.7 11.7 0 0 0-3.7 22.8c.6.1.8-.3.8-.6v-2.2c-3.3.7-4-1.4-4-1.4-.5-1.4-1.3-1.8-1.3-1.8-1.1-.7.1-.7.1-.7 1.2.1 1.8 1.2 1.8 1.2 1 1.8 2.7 1.3 3.4 1 .1-.8.4-1.3.7-1.6-2.6-.3-5.4-1.3-5.4-5.8 0-1.3.5-2.3 1.2-3.2-.1-.3-.5-1.5.2-3.1 0 0 1-.4 3.2 1.2a11 11 0 0 1 6 0C17.2 4.8 18.2 5.2 18.2 5.2c.7 1.6.3 2.8.2 3.1.8.9 1.2 1.9 1.2 3.2 0 4.5-2.8 5.5-5.4 5.8.4.4.8 1.1.8 2.2v3.3c0 .3.2.7.8.6A11.7 11.7 0 0 0 12 .6Z'
}
for (const icon of all('[data-i]')) {
  const key = icon.dataset.i
  const fill = ['play','github'].includes(key)
  icon.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true" stroke-linejoin="round" stroke-linecap="round" stroke-width="1.8" ' +
    (fill ? 'fill="currentColor"' : 'fill="none" stroke="currentColor"') + '><path d="' + icons[key] + '"/></svg>'
}

// Decorative waveform. No media data is sampled or transmitted.
function drawWave() {
  let svg = '<defs><linearGradient id="spectrum" x2="1" y2="0"><stop stop-color="#709fff" stop-opacity="0"/><stop offset=".25" stop-color="#7eacff"/><stop offset=".53" stop-color="#4569f9"/><stop offset=".78" stop-color="#9371ff"/><stop offset="1" stop-color="#af8efb" stop-opacity="0"/></linearGradient></defs>'
  let bars = ''
  for (let i=0; i<125; i++) {
    const x = i*4+2
    const height = 2 + (10+33*Math.sin(i*.083)**4+12*Math.cos(i*.175)**2) *
      (.26+.74*Math.sin(i*29.34)**2) * Math.sin(i*Math.PI/125)**.65
    bars += 'M'+x+' '+(74-height)+'V'+(74+height)
  }
  svg += '<path d="'+bars+'" stroke="url(#spectrum)" stroke-width="2.7" stroke-linecap="round"/>'
  for (const [x,y,time,color] of [[112,13,'01:00','#497bf1'],[245,105,'02:00','#405cf1'],[379,13,'03:00','#8758ef']]) {
    svg += '<g transform="translate('+x+' 0)" color="'+color+'"><path d="M0 74V'+(y+11)+'" stroke="currentColor" stroke-dasharray="3 3"/><circle cy="74" r="5" fill="currentColor" stroke="white" stroke-width="2"/><rect x="-26" y="'+y+'" width="52" height="21" rx="6" fill="white" stroke="currentColor" stroke-opacity=".35"/><text y="'+(y+14)+'" text-anchor="middle" fill="currentColor" font-size="11" font-family="Consolas,monospace" font-weight="bold">'+time+'</text></g>'
  }
  $('#wave').innerHTML = svg
}
drawWave()

const left = $('#left'), right = $('#right'), duration = $('#length'), round = $('#round')
const results = $('#results'), counts = $('#counts'), message = $('#message')
const cases = [[fixtures.toc,fixtures.ff],[fixtures.repeated,fixtures.ambiguous],[fixtures.repeated,fixtures.complete]]
const modes = {
  check: { preset:0, left:fixtures.toc, right:fixtures.ff, round:'floor', ready:true, sampleLeft:true },
  toc: { left:fixtures.toc, duration:'210', ready:true },
  cue: { left:fixtures.cue, duration:'76,149', ready:true }
}
let mode = 'check', source = 'toc', state = modes.check
let output = ''
const pendingText = new Map()
const limit = 2*1024*1024
const escape = text => text.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;')

function highlight(line, format) {
  const s = escape(line)
  if (format === 'toc') return s.replace(/^(\s*[\d:]+)/, '<span class="stamp">$1</span>')
  if (format === 'cue') return s.replace(/^(\s*[A-Z]+)/, '<span class="key">$1</span>')
  if (s.startsWith(';') || s.startsWith('#')) return '<span class="comment">'+s+'</span>'
  if (s.startsWith('[')) return '<span class="section">'+s+'</span>'
  return s.replace(/^([^=]+)=/, '<span class="key">$1</span>=')
}
function syncScroll(el) {
  const pre = el.previousElementSibling
  pre.style.width = el.clientWidth+'px'
  pre.style.height = pre.previousElementSibling.style.height = el.clientHeight+'px'
  pre.scrollTop = pre.previousElementSibling.scrollTop = el.scrollTop
  pre.scrollLeft = el.scrollLeft
}
function paint(el, reset=false) {
  const pre = el.previousElementSibling
  const nums = pre.previousElementSibling
  const lines = el.value.split('\n')
  const format = el === right ? 'ff' : mode === 'cue' ? 'cue' : 'toc'
  const simple = lines.length > 4000 || el.value.length > 150000
  nums.textContent = simple ? '' : lines.map((_,i)=>i+1).join('\n')
  if (simple) pre.textContent = el.value + '\u200b'
  else pre.innerHTML = lines.map(line=>highlight(line,format)).join('\n') + '\u200b'
  el.parentElement.style.setProperty('--gutter', simple ? '0px' : lines.length>99 ? '60px' : '')
  if (reset) el.scrollTop = el.scrollLeft = 0
  syncScroll(el)
}
function jump(el, line) {
  const lines = el.value.split('\n')
  const offset = lines.slice(0,line-1).reduce((n,s)=>n+s.length+1,0)
  el.focus({preventScroll:true})
  el.setSelectionRange(offset,offset+lines[line-1].length)
  el.scrollTop = Math.max(0,(line-2)*parseFloat(getComputedStyle(el).lineHeight))
  el.scrollLeft = 0
  el.scrollIntoView({block:'nearest'})
  syncScroll(el)
}
function add(parent,tag,cls,text) {
  const node = document.createElement(tag)
  node.className = cls
  node.textContent = text
  parent.append(node)
  return node
}
function row({kind,label,title,detail,toc,ff}) {
  const el = add(results,'div','entry','')
  add(el,'span','badge '+kind,label)
  add(el,'strong','',title)
  add(el,'span','',detail)
  const target = add(el,'div','jump','')
  if (toc) add(target,'button','','目录第 '+toc+' 行').onclick = ()=>jump(left,toc)
  if (ff && state.media) {
    add(target,'button','','成片第 '+ff+' 章').onclick = () => {
      previewDraft(false)
      const chapter = $('#chapters').children[ff-1]
      chapter.focus({preventScroll:true})
      chapter.scrollIntoView({block:'nearest'})
    }
  } else if (ff) add(target,'button','','章节表第 '+ff+' 行').onclick = ()=>jump(right,ff)
}
function summary(report) {
  const rows = [], normal = []
  const sourceLabel = state.media ? '成片' : '章节表'
  if (state.media) {
    const {text,warn} = tailNote(state.media.info)
    add(results,'p',warn?'tail warn':'tail',text)
  }
  for (const span of report.shift_runs) {
    const delta = span.delta_s
    const when = delta.startsWith('-') ? '提前 '+delta.slice(1) : '晚 '+delta
    add(results,'p','info','目录第 '+span.first_line+' 至 '+span.last_line+' 行，连续 '+span.count+' 章均'+when+' 秒。请检查这段之前是否有剪辑。')
  }
  for (const {title,line} of report.missing)
    rows.push({kind:'missing',label:'缺章',title,toc:line,detail:sourceLabel+'中缺少这一章'})
  for (const {title,line} of report.extra)
    rows.push({kind:'extra',label:'多余',title,ff:line,detail:'文本目录中没有这一章'})
  for (const {toc,ff} of report.title_conflicts)
    rows.push({kind:'conflict',label:'标题冲突',title:toc.title,toc:toc.line,ff:ff.line,detail:'显示时间相同，'+sourceLabel+'中的章节标题为「'+ff.title+'」，请确认'})
  for (const [pos,g] of report.groups.entries()) {
    for (const c of g.candidates) {
      const base = {title:c.title,toc:c.toc_line,ff:c.ff_line}
      const d = c.delta_s
      const diff = d === '0' ? '起点一致' : sourceLabel+(d.startsWith('-') ? '提前 '+d.slice(1) : '晚 '+d)+' 秒'
      if (g.kind === 'OK') normal.push({...base,kind:'ok',label:state.media?'匹配':'正常',detail:diff+(d==='0'?'':'，取整后一致')})
      else if (g.kind === 'SHIFT') rows.push({...base,kind:'shift',label:'偏移',detail:diff})
      else rows.push({...base,kind:'ambiguous',label:'候选',detail:'第 '+(pos+1)+' 组 · '+diff+'，需人工确认'})
    }
  }
  const ambiguous = report.groups.filter(g=>g.kind==='AMBIGUOUS').length
  for (const [kind,label,n] of [
    ['ok',state.media?'标题和起点匹配':'正常',normal.length],['missing','缺章',report.missing.length],
    ['extra','多余',report.extra.length],['shift','偏移',report.groups.filter(g=>g.kind==='SHIFT').length],
    ['conflict','标题冲突',report.title_conflicts.length],['ambiguous','歧义组',ambiguous]
  ]) if (n) add(counts,'span','badge '+kind,label+' '+n)
  if (ambiguous) add(results,'p','info','按顺序匹配后，目录有 '+report.unmatched_toc+' 节未配对，'+sourceLabel+'有 '+report.unmatched_ff+' 节未配对。以下同组候选不能同时成立。')
  rows.push(...normal)
  let cursor = 0
  function page() {
    for (const item of rows.slice(cursor,cursor+50)) row(item)
    cursor+=50
    $('#more').hidden = cursor>=rows.length
  }
  $('#more').onclick = page
  page()
}
function invalidate() {
  state.ready = false
  $('#to-export').hidden = true
  output = ''
  results.replaceChildren()
  counts.replaceChildren()
  message.textContent = ''
  $('#copy').disabled = $('#download').disabled = $('#more').hidden = true
  $('#more').onclick = null
  if (mode !== 'check') { right.value=''; paint(right,true) }
  const blocked = state.media && !state.media.check
  const needsToc = state.media && (state.sampleLeft || !left.value.trim())
  $('#run').disabled = Boolean(blocked || needsToc || pendingText.size)
  if (pendingText.size) add(results,'p','info','正在读取文本…')
  else if (blocked) add(results,'p','info',state.media.audit?'仅展示成片内的记录，未与目录核对。请检查上方审计结果。':state.media.error?'未核对。请更换成片或返回文本。':'正在读取成片章节…')
  else if (needsToc)
    add(results,'p','info','已提取 '+state.media.info.chapters.length+' 章，尚未与独立目录核对。请在左侧填入独立目录，再点击「开始核对」。')
  else add(results,'p','info',mode==='check'?'输入已更新，点击「开始核对」查看结果。':'输入已更新，点击「生成章节表」预览并下载。')
}
function run(event) {
  invalidate()
  if ($('#run').disabled) return
  $('#message').setAttribute('aria-live','polite')
  const checking = mode === 'check'
  try {
    for (const value of [left.value,state.media?'':right.value,duration.value]) {
      if (new Blob([value]).size>limit) throw Error('每份文本最多 2 MiB，请拆分后重试。')
    }
    if (!checking && !duration.value.trim())
      throw Error(mode==='cue'?'请按 FILE 顺序填写每个文件的帧数。':'请填写实际总时长（整数秒、MM:SS 或 HH:MM:SS）。')
    const nearest = round.value==='nearest'
    const r = JSON.parse(state.media ? state.media.check(left.value,nearest) :
      checking ? check_json(left.value,right.value,nearest) :
      export_json(mode,left.value,duration.value.trim().replace(/\s*[,，]\s*/g,',')))
    if (r.error) throw Error(r.error)
    results.replaceChildren()
    if (checking) {
      if (state.media) r.media = {...state.media.info, ff_line_unit:'chapter_1_based', rounding:round.value}
      output = JSON.stringify(r,null,2)
      summary(r)
      $('#to-export').hidden = false
    } else {
      output = right.value = r.text
      paint(right,true)
      $('#copy').disabled = false
      add(counts,'span','badge ok','已生成')
      add(results,'p','info','已按'+(mode==='cue'?'各文件的帧数':'目录和总时长')+'生成 FFmetadata 章节表。可下载后配合 FFmpeg 写入音视频。')
    }
    state.ready = true
    $('#download').disabled = false
    if (event && checking) $('#report').scrollIntoView({block:'nearest'})
  } catch(e) {
    output = ''
    results.replaceChildren()
    message.textContent = e.message
    add(results,'p','info','请检查输入后重试。')
    if (event) message.scrollIntoView({block:'nearest'})
  }
}

function mark(group,key,current) {
  for (const button of all(group)) button.setAttribute('aria-pressed',String(button.dataset[key]===current))
}
function setMode(next) {
  pendingText.clear()
  if (next!==mode && state.media?.pending) {
    state.media = {name:state.media.name,error:'已停止读取，请重新选择成片。'}
  }
  if (mode !== next) diff.cancelPending()
  $('#single').hidden = next==='diff' || next==='write'
  $('#diff').hidden = !$('#single').hidden
  if (next==='diff' || next==='write') {
    if (mode!==next) {
      draftRevision++
      clearTimeout(copyTimer)
      mode = next
      state = {}
    }
    mark('[data-mode]','mode',next)
    diff.setWriting(next==='write')
    if (next==='write') {
      $('h1').textContent='把目录写入成片'
      $('#description').textContent='添加或替换全部章节。音视频不转码，校验通过后下载新副本。'
      return
    }
    $('h1').textContent = '原件与成片对照'
    $('#description').textContent = '检查改标签或重新封装后，章节的标题、起点和终点发生了哪些变化。'
    return
  }
  mode = next
  state = modes[mode]
  const checking = mode==='check', cue = mode==='cue'
  mark('[data-mode]','mode',checking?'check':'export')
  mark('[data-source]','source',source)
  mark('[data-preset]','preset',state.custom?'':String(state.preset))
  $('h1').textContent = checking?'音视频章节核对':'章节格式转换'
  $('#description').textContent = checking?'对照文本目录与成片或章节表，找出漏章、时间偏移和同名歧义。':'将文本目录或 CUE 分轨表转换为 FFmetadata 章节表。'
  $('#formats').hidden = $('#duration').hidden = $('#copy').hidden = checking
  $('#presets').hidden = $('#rounding').hidden = !checking
  $('#left-label').textContent = cue?'CUE 分轨表':'文本目录'
  $('#left-ext').textContent = cue?'.cue':'.txt'
  round.value = state.round || 'floor'
  showSource()
  $('#duration span').textContent = cue?'各文件帧数（75 帧/秒）':'总时长'
  duration.placeholder = cue?'例如 76,149':'210 或 03:30'
  $('#run span').textContent = checking?'开始核对':'生成章节表'
  $('#result-title').textContent = checking?'核对结果':'转换结果'
  $('#download span').textContent = checking?'下载 JSON':'下载 .ffmeta'
  left.placeholder = cue?'粘贴音频 CUE 分轨表':'00:00 开场\n01:00 例题'
  right.placeholder = checking?'粘贴以 ;FFMETADATA1 开头的章节表':'生成的章节表将在这里显示'
  left.value = state.left
  right.value = state.right || ''
  right.readOnly = !checking
  duration.value = state.duration || ''
  paint(left,true)
  paint(right,true)
  if (state.ready) run()
  else invalidate()
}
function edit(el) {
  pendingText.delete(el)
  if (mode!=='check' && el===left && !state.custom) duration.value = ''
  state.left = left.value
  state.custom = true
  if (mode==='check') {
    if (el===left) state.sampleLeft = false
    state.right = right.value
    mark('[data-preset]','preset','')
  } else state.duration = duration.value
  invalidate()
  if (el!==duration) paint(el)
}
function reload(preset) {
  if (state.custom && (left.value || right.value || duration.value || state.media) && !confirm('用示例替换当前输入？')) return
  if (mode==='check') {
    state.media = null
    state.sampleLeft = true
    state.preset = preset
    ;[state.left,state.right] = cases[preset]
    state.round = 'floor'
  } else {
    state.left = fixtures[mode]
    state.duration = mode==='cue'?'76,149':'210'
  }
  state.ready = true
  state.custom = false
  setMode(mode)
}
for (const button of all('[data-mode]')) button.onclick = () => setMode(button.dataset.mode==='export'?source:button.dataset.mode)
for (const button of all('[data-source]')) button.onclick = () => setMode(source=button.dataset.source)
for (const button of all('[data-preset]')) button.onclick = () => reload(Number(button.dataset.preset))
$('#reset').onclick = () => reload(state.preset)
$('#clear').onclick = () => {
  if (state.custom && (left.value || right.value || duration.value || state.media) && !confirm('清空本页的输入和结果？')) return
  pendingText.clear()
  state.media = null
  showSource()
  left.value = right.value = duration.value = ''
  edit(left)
  paint(right,true)
  left.focus()
}
round.onchange = () => {
  state.round = round.value
  refreshDraft(!$('#draft-preview').hidden)
  if (state.media && !state.ready) invalidate()
  else run()
}
duration.oninput = () => edit(duration)
$('#run').onclick = run
$('#to-export').onclick = () => {
  if (mode!=='check' || !state.ready) return
  const toc = modes.toc
  if (toc.custom && (toc.left || toc.duration) && !confirm('用核对页的左侧原文替换转换页的目录并清空总时长？')) return
  Object.assign(toc,{left:left.value,duration:'',custom:true,ready:false})
  source = 'toc'
  setMode(source)
  duration.focus()
}
$('#guide').onclick = () => $('#help').showModal()
$('#close').onclick = () => $('#help').close()
document.addEventListener('keydown',event=>{
  if ($('dialog[open]')) return
  if (mode==='diff' || mode==='write') return
  if ((event.ctrlKey || event.metaKey) && event.key==='Enter' && !$('#help').open) {
    event.preventDefault()
    run(event)
  }
})
$('#copy').onclick = async () => {
  if (!output || mode==='check') return
  try {
    await navigator.clipboard.writeText(output)
    message.textContent = ''
    $('#copy').lastChild.textContent='已复制'
    setTimeout(()=>$('#copy').lastChild.textContent='复制',1400)
  } catch {
    right.select()
    message.textContent = '浏览器未允许复制，已选中预览，请按 Ctrl / ⌘ + C。'
  }
}
$('#download').onclick = () => {
  if (!output) return
  const json = mode==='check'
  downloadText(json ? 'moonchapters-report.json' : 'chapters.ffmeta',output,json)
}
function downloadText(name, text, json) {
  const link = document.createElement('a')
  link.download = name
  link.href = URL.createObjectURL(new Blob([text],{type:(json?'application/json':'text/plain')+';charset=utf-8'}))
  link.click()
  setTimeout(()=>URL.revokeObjectURL(link.href),30000)
}
const mediaPicker = $('#media-file')
const mediaButton = $('#pick-media')
const supported = /\.(mp4|m4b|m4a)$/i
const isMedia = file => supported.test(file.name) || /^(audio|video)\//.test(file.type) ||
  /\.(mkv|mka|mov|webm|avi|mp3|wav|flac)$/i.test(file.name)

const preview = $('#draft-preview'), copyDraft = $('#copy-draft'), toggleDraft = $('#toggle-draft')
const draftNote = $('#draft-note')
let draftRevision = 0
let copyTimer
let draftHint = ''

function previewDraft(show) {
  preview.hidden = !show
  $('#chapters').hidden = show
  toggleDraft.textContent = show ? '返回章节' : '预览草稿'
  toggleDraft.setAttribute('aria-expanded', String(show))
  draftNote.textContent = draftHint
}

function refreshDraft(keepPreview = false) {
  // A clipboard promise may settle after the user has changed files or modes.
  draftRevision++
  clearTimeout(copyTimer)
  $('#copy-draft span').textContent = '复制目录草稿'
  const media = state.media
  $('#draft-tools').hidden = !media?.draft
  const result = media?.draft ? JSON.parse(media.draft(round.value==='nearest')) : {}
  preview.value = result.text || ''
  preview.scrollTop = preview.scrollLeft = 0
  copyDraft.disabled = toggleDraft.disabled = !result.text
  const numbered = media?.info?.chapters.every(c => /^(?:chapter\s*\d+|\d+|第\s*\d+\s*章)$/i.test(c.title))
  draftHint = result.error || (numbered ? '标题仅有编号，建议补充内容名称。' : '')
  previewDraft(keepPreview && Boolean(result.text))
}

toggleDraft.onclick = () => previewDraft(preview.hidden)
copyDraft.onclick = async () => {
  if (!preview.value || copyDraft.disabled) return
  const revision = draftRevision
  clearTimeout(copyTimer)
  copyDraft.disabled = true
  draftNote.textContent = draftHint
  $('#copy-draft span').textContent = '复制目录草稿'
  try {
    await navigator.clipboard.writeText(preview.value)
    if (revision !== draftRevision) return
    $('#copy-draft span').textContent = '已复制草稿'
    copyTimer = setTimeout(() => { $('#copy-draft span').textContent = '复制目录草稿' }, 1600)
  } catch {
    if (revision !== draftRevision) return
    previewDraft(true)
    preview.focus()
    preview.select()
    draftNote.textContent = '无法访问剪贴板，已选中草稿，请按 Ctrl / ⌘ + C。'
  } finally {
    if (revision === draftRevision) copyDraft.disabled = false
  }
}

// The library owns pairing and precision. Never recompute differences using
// the rounded timestamps shown in the chapter list.
function auditSeconds(value) {
  return value.replace(/\/1$/, '')+' 秒'
}
function auditRows(a) {
  const issues = [], residuals = [], same = []
  const qt = a.quicktime, nero = a.nero || []
  const single = (side, id, label) => {
    const q = side==='qt'
    issues.push({label, q:q?id:null, n:q?null:id})
  }
  for (const id of a.zero_qt) single('qt',id,'时长为零')
  for (const id of a.nonincreasing_nero) single('nero',id,'起点未递增')
  for (const id of a.unpaired_qt) single('qt',id,'未配对')
  for (const id of a.unpaired_nero) single('nero',id,'未配对')
  for (const p of a.pairs) {
    const labels = []
    if (p.group) labels.push('候选组 '+p.group)
    if (p.title_differs) labels.push('标题不同')
    const when = p.delta_s.startsWith('-') ? '早 ' : '晚 '
    if (p.timing !== 'exact') {
      const diff = 'Nero '+when+auditSeconds(p.delta_s.replace(/^-/, ''))
      labels.push(p.timing==='shifted' ? diff : '刻度内微差 · '+diff)
    }
    const target = p.group || p.title_differs || p.timing==='shifted' ? issues :
      p.timing==='within-precision' ? residuals : same
    target.push({q:p.quicktime,n:p.nero,label:labels.join(' · ') || '一致'})
  }
  if (a.pairing_error || a.source==='qt-only' || a.source==='nero-only') {
    for (const x of qt) same.push({q:x.chapter,label:'单表记录'})
    for (const x of nero) same.push({n:x.chapter,label:'单表记录'})
  }
  return [...issues,...residuals,...same]
}
function showAudit(media) {
  const a = media?.audit
  const panel = $('#audit'), alert = $('#audit-alert'), rows = $('#audit-rows')
  const more = $('#audit-more'), save = $('#audit-save')
  panel.hidden = !a
  panel.open = false
  alert.hidden = true
  rows.replaceChildren()
  alert.replaceChildren()
  more.onclick = save.onclick = null
  if (!a) return
  const qt = a.quicktime, nero = a.nero || []
  const blocked = !media.check
  const items = auditRows(a)
  const state = $('#audit-state')
  const damaged = a.zero_qt.length || a.nonincreasing_nero.length
  const single = a.source.endsWith('-only')
  const summary = []
  if (damaged) summary.push('时间异常')
  if (a.source==='conflict') summary.push('两套记录冲突')
  if (single) summary.push('仅一套记录')
  if (a.pairing_error) summary.push('配对未完成')
  state.textContent = summary.join(' · ') || '标题与起点相符'
  state.className = 'badge '+(blocked?'shift':single?'ambiguous':'ok')
  const scope = ['QuickTime '+qt.length+' 章 · Nero '+(a.nero ? nero.length+' 章' : '未找到')]
  if (a.pairing_error) scope.push(a.pairing_error)
  if (single) scope.push('缺少另一套记录，无法交叉验证')
  if (a.nero) scope.push('Nero 仅记录起点')
  if (!a.playback) {
    const unknown = a.track_times.filter(t=>!t.duration)
    const reason = unknown.length
      ? '无法核实轨道 '+unknown.map(t=>t.id).join('、')+' 的时长或编辑范围'
      : '音视频轨道的时长不一致'
    scope.push(reason+'，未核对片尾')
  }
  if (a.pairs.some(p=>p.group)) scope.push('同组候选不能同时成立')
  if (!blocked && !single) scope.push('仅比较内嵌记录，内容仍需独立目录确认')
  $('#audit-scope').textContent = scope.join('。')+'。'
  save.onclick = () => downloadText('moonchapters-audit.json',JSON.stringify(a,null,2),true)
  function render(parent, item) {
    const line = add(parent,'div','audit-line','')
    add(line,'strong','',item.label)
    for (const [source, data, id] of [['QuickTime', qt, item.q],['Nero', nero, item.n]]) {
      if (!id) continue
      const x = data[id-1]
      const cell = add(line,'div','','')
      add(cell,'small','',source+' 第 '+id+' 章 · '+auditSeconds(x.start))
      add(cell,'bdi','',x.title)
    }
  }
  if (blocked) {
    panel.open = true
    alert.hidden = false
    if (items.length) render(alert,items[0])
    if (media.file && qt.length && nero.length > qt.length) {
      add(alert,'button','recovery-link','检查单文件找回').onclick = () => openRecovery(media.file)
    }
    add(alert,'button','','查看全部记录 ↓').onclick = () => {
      panel.open = true
      panel.scrollIntoView({block:'start'})
      panel.querySelector('summary').focus({preventScroll:true})
    }
  }
  let cursor = 0
  function page() {
    for (const item of items.slice(cursor,cursor+32)) render(rows,item)
    cursor += 32
    more.hidden = cursor>=items.length
  }
  more.onclick = page
  page()
}

function showSource() {
  refreshDraft()
  const media = state.media
  const checking = mode==='check'
  $('#right-label').textContent = !checking?'FFmetadata 预览':media?'成片章节':'成片或章节表'
  $('[data-import=right]').hidden = !checking || Boolean(media)
  $('#back-text').hidden = $('#media-panel').hidden = !media
  right.parentElement.hidden = Boolean(media)
  mediaButton.hidden = !checking
  mediaButton.querySelector('strong').textContent = media?.name || '拖入或选择成片'
  mediaButton.querySelector('span').textContent = media?'更换成片':'MP4 · M4B · M4A'
  mediaButton.title = media?.name || ''
  const status = $('#media-status'), list = $('#chapters')
  list.replaceChildren()
  status.textContent = ''
  status.className = ''
  showAudit(media)
  if (!media) return
  if (!media.info) {
    status.className = media.error?'warn':''
    status.textContent = media.error || '正在本地读取章节…'
    return
  }
  const {playback,chapters} = media.info
  status.textContent = 'QuickTime · '+chapters.length+' 章 · '+(playback?'播放时长 '+clock(playback):'播放时长未确认')
  for (const [i,chapter] of chapters.entries()) {
    const item = add(list,'li','','')
    item.tabIndex = -1
    add(item,'small','',i+1)
    add(item,'time','stamp',clock(chapter.start)).title = chapter.start+' 秒'
    add(item,'span','',chapter.title)
  }
  list.scrollTop = 0
}

async function loadMedia(file) {
  // Object identity cancels obsolete reads without discarding edits to the TOC.
  const media = {name:file.name, file, pending:true}
  pendingText.delete(right)
  state.media = media
  state.custom = true
  mark('[data-preset]','preset','')
  invalidate()
  showSource()
  const active = () => state.media===media
  try {
    if (!supported.test(file.name)) throw Error('请选择 MP4、M4B 或 M4A 文件。')
    const loaded = await readMedia(file,open_audit_media,active)
    if (!active()) return
    Object.assign(media,loaded)
  } catch (err) {
    if (!active()) return
    media.error = err instanceof DOMException ? '无法读取文件，请重新选择。' : err.message
  }
  media.pending = false
  showSource()
  if (media.check && !state.sampleLeft && left.value.trim()) run()
  else invalidate()
}
mediaButton.onclick = () => {
  mediaPicker.value = ''
  mediaPicker.click()
}
mediaPicker.onchange = () => {
  const file = mediaPicker.files[0]
  mediaPicker.value = ''
  if (mode==='check' && file) loadMedia(file)
}
$('#back-text').onclick = () => {
  pendingText.delete(right)
  state.media = null
  showSource()
  paint(right,true)
  invalidate()
  right.focus()
}

async function loadFile(el,file) {
  if (!file || el.readOnly) return
  const current = Symbol()
  pendingText.set(el,current)
  invalidate()
  try {
    if (file.size>limit) throw Error('单个文件不能超过 2 MiB。')
    const bytes = await file.arrayBuffer()
    const text = new TextDecoder('utf-8',{fatal:true}).decode(bytes)
    if (text.includes('\0')) throw Error('请使用 UTF-8 纯文本。')
    if (pendingText.get(el)!==current) return
    if (el===right && state.media) {
      state.media = null
      showSource()
    }
    el.value = text
    if (mode!=='check') duration.value = ''
    edit(el)
    paint(el,true)
    if (el===left && state.media?.check && text.trim()) run()
  } catch (error) {
    if (pendingText.get(el)!==current) return
    pendingText.delete(el)
    invalidate()
    message.textContent = '未导入，保留原有内容。'+(error instanceof TypeError?'请选择 UTF-8 纯文本文件。':error.message)
  }
}
const picker = $('#picker')
for (const el of [left,right]) {
  el.oninput = () => edit(el)
  el.onscroll = () => syncScroll(el)
  const card = el.closest('article')
  card.querySelector('[data-import]').onclick = () => {
    picker.value = ''
    picker.accept = el===right?'.ffmeta,.ffmetadata,.txt':mode==='cue'?'.cue,.txt':'.txt,.md'
    picker.onchange = () => loadFile(el,picker.files[0])
    picker.click()
  }
}
const editors = $('.editors')
function endDrag() {
  diff.endDrag()
  editors.classList.remove('drag-unknown')
  for (const card of all('.editor.drag')) card.classList.remove('drag')
}
document.addEventListener('dragover',event=>{
  if (!event.dataTransfer.types.includes('Files')) return
  event.preventDefault()
  if ($('dialog[open]')) return
  if (mode==='diff' || mode==='write') return diff.hover(event)
  // A file name may only become available on drop. Don't guess the destination.
  const type = event.dataTransfer.items[0]?.type
  const unknown = mode==='check' && (!type || type==='application/octet-stream')
  editors.classList.toggle('drag-unknown',unknown)
  const target = mode==='check' && /^(audio|video)\//.test(type)?
    $('#target'):event.target.closest('.editor')
  for (const card of all('.editors .editor')) card.classList.toggle('drag',!unknown && card===target && !card.querySelector('.code textarea').readOnly)
})
document.addEventListener('dragleave',endDrag)
document.addEventListener('drop',event=>{
  endDrag()
  if (!event.dataTransfer.types.includes('Files')) return
  event.preventDefault()
  if ($('dialog[open]')) return
  const files = event.dataTransfer.files
  if (mode==='diff' || mode==='write') return diff.drop(files,event.target)
  if (files.length!==1) {
    invalidate()
    message.textContent = '每次只能导入一个文件。'
    return
  }
  const file = files[0]
  if (isMedia(file) || event.target.closest('#pick-media') && !/\.(ffmeta|ffmetadata|txt)$/i.test(file.name)) {
    if (mode==='check') loadMedia(file)
    else message.textContent = '请在「章节核对」中导入成片。'
    return
  }
  const el = event.target.closest('.editor')?.querySelector('.code textarea')
  if (el) loadFile(el,file)
})
// Draft diagnostics can change the height of both editor cards.
const resize = new ResizeObserver(entries => {
  for (const {target} of entries) syncScroll(target)
})
for (const el of [left,right]) resize.observe(el)
const openRecovery = setupRecovery({$,add,fixtures,feedRanges,open_nero_recovery,inspect_file,open_aac,checkAudio,rebuildCopy,clock,supported})
setupListening({$,add,fixtures,inspect_file,feedRanges,open_rebuild,open_aac,checkAudio,audioDifference,rebuildCopy,clock})
setupSample({$,add,fixtures,readMedia,open_audit_media,feedRanges,inspect_file,open_toc,rebuildCopy,clock})
const diff = createDiff({ createRepair, open_aac, open_repair, open_rebuild, open_toc, $, add, downloadText, feedRanges, inspect_file, compare_files, clock, supported, active:()=>mode==='diff' || mode==='write' })
setMode('check')
