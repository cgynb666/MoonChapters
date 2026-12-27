// Keep the original File for an optional, explicit repair preview.
// Replacing the slot revokes any pending read before it can update the page.
export function createDiff({ createRepair, open_aac, open_repair, open_rebuild, open_toc, $, add, downloadText, feedRanges, inspect_file, compare_files, clock, supported, active }) {
  const cards = [0,1].map(i=>$('[data-side="'+i+'"]'))
  const slots = [null,null]
  const directory=$('#write-text'), fileBox=$('#write-file'), writeCard=$('#write-card')
  let writing=false, otherSlots=[null,null], textJob=null, importError=''
  const originalHint=$('.repair-hint').textContent
  const names = ['原件','成片']
  const tables = {quicktime:'QuickTime',nero:'Nero'}
  const save = $('#diff-download'), swap = $('#diff-swap'), error = $('#diff-error')
  const notes = $('#diff-notes'), groups = $('#diff-groups')
  const resetRepair = createRepair({$,add,clock,slots,active,open_aac, open_repair, open_rebuild,open_toc,writing:()=>writing,directory,reading:()=>!!textJob || !!importError,inspect_file,feedRanges})
  let result = ''

  function describe(a) {
    const parts = []
    if (a.quicktime.length) parts.push('QuickTime '+a.quicktime.length+' 章')
    if (a.nero) parts.push('Nero '+a.nero.length+' 章')
    if (a.source==='none') parts.push('没有可读章节')
    parts.push(a.playback ? '时长 '+clock(a.playback) : '时长未知')
    return parts.join(' · ')
  }
  function warnings(a) {
    const items = []
    if (a.source==='conflict') items.push('文件内的两套记录冲突')
    if (a.zero_qt.length) items.push('QuickTime 零时长章号 '+a.zero_qt.join('、'))
    if (a.nonincreasing_nero.length) items.push('Nero 起点未递增的章号 '+a.nonincreasing_nero.join('、'))
    if (a.pairing_error) items.push(a.pairing_error)
    return items
  }
  function card(i) {
    const slot = slots[i], el = cards[i].querySelector('.diff-pick')
    el.replaceChildren()
    const a = slot?.audit
    add(el,'strong','',slot?.name || '拖入或选择'+names[i])
    const line = a ? describe(a) : slot?.pending ? '正在本地读取…' :
      slot?.error || (writing ? 'MP4 / M4B / M4A · 无需已有章节' : i ? '处理后的文件' : '未修改的文件')
    add(el,'span',slot?.error?'diff-warning':'',line)
    if (a) for (const text of warnings(a)) add(el,'span','diff-warning',text)
  }
  function changeLabel(value, timing, field) {
    if (!value || timing==='exact') return ''
    const delta = value.replace(/^-/,'').replace(/\/1$/,'')
    return field+(value.startsWith('-')?'提前 ':'推迟 ')+delta+' 秒'+
      (timing==='within-precision'?'（刻度内微差）':'')
  }
  function table(t, data) {
    const block = add(groups,'section','diff-table','')
    const heading = tables[t.before]+(t.before===t.after?'':' → '+tables[t.after])
    add(block,'h3','',heading)
    if (t.pairing_error) {
      const a = data.original[t.before].length
      const b = data.processed[t.after].length
      const known = a===b ? '两侧均为 '+a+' 章，标题序列不同' : '原件 '+a+' 章，成片 '+b+' 章'
      add(block,'p','info',known+'。未完成逐章配对。'+t.pairing_error)
      return
    }
    const changes = [], normal = []
    for (const id of t.unmatched_before) changes.push({before:id,label:'仅原件 · 未配对'})
    for (const id of t.unmatched_after) changes.push({after:id,label:'仅成片 · 未配对'})
    for (const p of t.pairs) {
      const label = [p.group?'候选组 '+p.group+' · 待确认':'', p.title_differs?'标题变化':'',
        changeLabel(p.delta_s,p.timing,'起点'),changeLabel(p.end_delta_s,p.end_timing,'终点')].filter(Boolean).join('，')
      const issue = p.group || p.title_differs || p.timing==='shifted' || p.end_timing==='shifted'
      const rows = label ? changes : normal
      rows.push({...p,label:label || (p.end_timing?'标题与起止相同':'标题与起点相同'),issue})
    }
    function row(parent,p) {
      const el = add(parent,'div','audit-line','')
      add(el,'strong',p.issue===false?'':'diff-warning',p.label)
      for (const [i,records,id] of [[0,data.original[t.before],p.before],[1,data.processed[t.after],p.after]]) {
        const cell = add(el,'div','','')
        if (!id) { cell.textContent='—'; continue }
        const x = records[id-1]
        const exact = n=>n.replace(/\/1$/,'')
        add(cell,'small','',names[i]+'第 '+id+' 章 · '+exact(x.start)+(x.end?' 至 '+exact(x.end):'')+' 秒')
        add(cell,'bdi','',x.title)
      }
    }
    function render(parent,items) {
      let cursor = 0
      const list = add(parent,'div','','')
      const more = add(parent,'button','diff-more','显示更多记录')
      more.onclick = () => {
        for (const p of items.slice(cursor,cursor+30)) row(list,p)
        cursor += 30
        more.hidden = cursor>=items.length
      }
      more.onclick()
    }
    if (changes.length) render(block,changes)
    if (normal.length) {
      const details = add(block,'details','','')
      add(details,'summary','',normal.length+' 对记录的可比字段相同')
      details.ontoggle = () => {
        if (!details.open) return
        details.ontoggle = null
        render(details,normal)
      }
    }
  }
  async function readText(file,media) {
    if (!active() || !writing || !file) return
    if (directory.value.trim() && !confirm('用导入的文件替换当前文字目录？')) return
    const job=textJob=Symbol()
    importError=error.textContent=''
    if (media) load(1,media)
    resetRepair()
    try {
      if (file.size>2097152) throw Error('目录文件不能超过 2 MiB。')
      const text=new TextDecoder('utf-8',{fatal:true}).decode(await file.arrayBuffer())
      if (job!==textJob) return
      if (!text.trim() || text.includes('\0')) throw Error('请选择非空 UTF-8 文字目录。')
      directory.value=text
    } catch (err) {
      if (job!==textJob) return
      error.textContent=err instanceof TypeError || err instanceof DOMException ?
        '读取失败，请使用 UTF-8 纯文本。' : err.message
      importError=error.textContent+=' 已保留原目录，请编辑或重新导入后再预览。'
      textJob=null
      return
    }
    textJob=null
    resetRepair()
  }
  $('#write-import').onclick=()=>fileBox.click()
  fileBox.onchange=()=>{
    const file=fileBox.files[0]
    fileBox.value=''
    readText(file)
  }
  directory.oninput=()=>{
    textJob=null
    importError=error.textContent=''
    resetRepair()
  }
  function paint() {
    resetRepair()
    result = ''
    notes.replaceChildren()
    groups.replaceChildren()
    save.disabled = true
    swap.disabled = slots.some(s=>s?.pending) || !slots.every(Boolean)
    cards.forEach((_,i)=>card(i))
    if (writing) return
    if (!slots.every(s=>s?.audit)) {
      notes.textContent = slots.some(s=>s?.error) ? '对照未完成，请更换读取失败的文件。' :
        slots.some(s=>s?.pending) ? '正在读取章节…' : '放入两份文件后自动对照。可一次拖入两份，请确认左右顺序。'
      return
    }
    result = compare_files(slots[0].handle,slots[1].handle)
    const data = JSON.parse(result)
    const label = !data.tables.length ? '没有可对照的章节' :
      data.changed ? '发现变化' : data.needs_review ? '证据有限' : '可比字段未见明确变化'
    add(notes,'span','badge '+(data.changed||data.needs_review?'shift':'ok'),label)
    if (data.needs_review) add(notes,'span','badge ambiguous','需要复核')
    const text = ['按来源分别列出，变化不一定是错误']
    if (data.tables.some(t=>t.pairs.some(p=>p.group))) text.push('同组是不同配对方案，请勿按候选条数累计变化')
    if (data.tables.some(t=>t.pairing_error)) text.push('有章节表超出配对限制，原始记录见 JSON')
    if (data.sources_changed) text.push('章节来源发生变化，请检查两侧记录')
    if (!data.playback_delta_s) text.push('播放时长未能核对')
    else if (data.playback_delta_s!=='0/1') text.push('播放时长差（成片减原件）为 '+data.playback_delta_s.replace(/\/1$/,'')+' 秒')
    if (!data.tables.some(t=>t.before==='quicktime' && t.after==='quicktime')) text.push('缺少可互比的章节终点')
    if (slots[0].name===slots[1].name) text.push('两份文件同名，请确认选择')
    add(notes,'p','',text.join('。')+'。')
    for (const t of data.tables) table(t,data)
    save.disabled = false
  }
  async function load(i,file) {
    error.textContent = writing ? importError : ''
    const slot = slots[i] = {file,name:file.name,pending:true}
    const current = () => active() && slots[i]===slot
    paint()
    try {
      if (!supported.test(file.name)) throw Error('请选择 MP4、M4B 或 M4A。')
      const next = inspect_file(file.size,handle=>{slot.handle=handle})
      const reply = await feedRanges(file,next,current)
      if (!current()) return
      slot.audit = reply.audit
    } catch (err) {
      if (!current()) return
      slot.error = err instanceof DOMException ? '文件读取失败，请重新选择。' : err.message
    }
    slot.pending = false
    paint()
  }
  for (const [i,section] of cards.entries()) {
    const input = section.querySelector('input')
    section.querySelector('button').onclick = () => { input.value=''; input.click() }
    input.onchange = () => {
      const file = input.files[0]
      input.value=''
      if (active() && file) load(i,file)
    }
  }
  swap.onclick = () => { error.textContent=''; slots.reverse(); paint() }
  $('#diff-clear').onclick = () => {
    if (writing) {
      if (directory.value && !confirm('清空文字目录和成片？')) return
      directory.value=importError=''
      textJob=null
    }
    error.textContent=''
    slots.fill(null)
    paint()
  }
  save.onclick = () => {
    if (result) downloadText('moonchapters-diff.json',result,true)
  }
  function endDrag() { cards.forEach(c=>c.classList.remove('drag')) }
  paint()
  return {
    endDrag,
    setWriting(on) {
      if (on===writing) return
      writing=on
      const old=slots.slice()
      slots.splice(0,2,...otherSlots)
      otherSlots=old
      error.textContent=on?importError:''
      $('#diff .private').lastChild.textContent=on?'本地处理 · 仅生成副本':'本地只读 · MP4 / M4B / M4A'
      cards[0].hidden=swap.hidden=$('#diff-report').hidden=on
      writeCard.hidden=!on
      $('#diff').setAttribute('aria-label',on?'写入章节':'双文件对照')
      $('#diff-clear').lastChild.textContent=on?'清空输入':'清空对照'
      cards[1].querySelector('small').textContent=on?'保留原文件':'处理后'
      $('#repair-save').textContent=on?'下载章节副本':'下载修复副本'
      $('#repair-heading').textContent=on?'写入预览':'修复成片章节'
      $('#basis-label').hidden=$('#repair-basis').hidden=on
      $('.repair-hint').textContent=on?'没有章节时将新增章节轨。已有章节会被整份目录替换，原来的小数秒起点不会保留。':originalHint
      paint()
    },
    hover(event) {
      endDrag()
      event.target.closest('[data-side]')?.classList.add('drag')
    },
    drop(files,target) {
      if (writing) {
        const media=Array.from(files).filter(f=>supported.test(f.name))
        const txt=Array.from(files).filter(f=>/\.txt$/i.test(f.name))
        if (media.length>1 || txt.length>1 || media.length+txt.length!==files.length) {
          error.textContent='请选择一份成片或 TXT 目录，也可以一起拖入。'
          resetRepair()
          return
        }
        if (txt.length) readText(txt[0],media[0])
        else if (media.length) load(1,media[0])
        return
      }
      if (files.length===2) {
        slots.fill(null)
        load(0,files[0])
        load(1,files[1])
        return
      }
      const side = target.closest('[data-side]')?.dataset.side
      const i = side===undefined ? slots.indexOf(null) : Number(side)
      if (files.length!==1 || i<0) {
        error.textContent='请拖到对应的文件栏，或一次拖入两份。当前选择已保留。'
        return
      }
      load(i,files[0])
    },
    cancelPending() {
      if (textJob) {
        importError=error.textContent='已停止读取目录，请编辑或重新导入后再预览。'
      }
      textJob=null
      endDrag()
      for (const [i,s] of slots.entries()) {
        if (s?.pending) slots[i]={name:s.name,error:'已停止读取，请重新选择。'}
      }
      paint()
    }
  }
}
