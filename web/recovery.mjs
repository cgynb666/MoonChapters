// A single file is the only input. No selection, reference or object URL is
// shared with the editor. Treat every returned title and filename as text.
export function setupRecovery({$,add,fixtures,feedRanges,open_nero_recovery,inspect_file,
                               open_aac,checkAudio,rebuildCopy,clock,supported}) {
  const dialog=$('#recover'), input=$('#recover-input'), confirm=$('#recover-confirm')
  const save=$('#recover-save'), json=$('#recover-json'), sample=$('#recover-bad')
  const rows=$('#recover-chapters'), line=$('#recover-line')
  const number=n=>Number(n).toLocaleString('zh-CN')
  let revision=0
  function release(link) {
    if (link.hasAttribute('href')) URL.revokeObjectURL(link.href)
    link.removeAttribute('href')
    link.hidden=true
  }
  function offer(link,blob) {
    release(link)
    link.href=URL.createObjectURL(blob)
    link.hidden=false
  }
  function report(data,copyAudio=null) {
    const text=JSON.stringify({verified:!!copyAudio,copy_audio:copyAudio,recovery:data},null,2)
    offer(json,new Blob([text],{type:'application/json'}))
    json.textContent=copyAudio?'下载核验记录（JSON）':'下载依据（JSON）'
  }
  function status(state,title,note) {
    dialog.dataset.result=state
    $('#recover-status').textContent=title
    $('#recover-detail').textContent=note
  }
  function reset() {
    revision++
    confirm.onclick=null
    for (const a of [save,json,sample]) release(a)
    rows.replaceChildren()
    line.replaceChildren()
    $('#recover-before').replaceChildren()
    $('#recover-why').open=false
    $('#recover-plan').hidden=confirm.hidden=$('#recover-warning').hidden=true
    $('#recover-file').textContent=$('#recover-source').textContent=''
    input.value=''
    status('idle','','')
  }
  function preview(q) {
    const chapters=q.planned.quicktime
    const kept=q.boundaries.filter(r=>r.retained_sample!==null).length
    const total=chapters.length
    const end=clock(chapters[total-1].end)
    const before=$('#recover-before')
    const observed=q.boundaries.reduce((sum,r)=>sum+BigInt(r.observed_ticks||0),0n)
    const length=q.boundaries.reduce((sum,r)=>sum+BigInt(r.duration_ticks),0n)
    $('#recover-short').textContent=clock(observed+'/'+q.planned.previous_hz)
    const format=n=>number(n)+' Hz'
    for (const [i,c] of chapters.entries()) {
      const r=q.boundaries[i], missing=r.retained_sample===null
      const segment=add(line,'span',missing?'lost':'kept','')
      // For presentation only. The writer consumes the integer plan from MoonBit.
      segment.style.flexGrow=String(Number(r.duration_ticks))
      if (!missing) add(before,'span','kept','').style.flexGrow=String(Number(r.observed_ticks))
      const row=add(rows,'li',segment.className,'')
      const time=add(row,'time','',clock(c.start))
      time.title=c.start+' 秒'
      add(row,'bdi','',c.title)
      add(row,'span','',missing?'找回':'保留标题')
    }
    add(before,'span','gap','').style.flexGrow=String(Number(length-observed))
    rows.scrollTop=0
    $('#recover-duration').textContent=end
    $('#recover-model').textContent='原轨长度按保留章的样本时长累加。原章节时钟为 '+format(q.planned.previous_hz)+'，有 '+
      (total-kept)+' 章的时长超过了旧写入器的单章上限。用 '+format(q.planned.chapter_hz)+
      ' 重新记录章节，完整保留原目录的起点。'
    $('#recover-plan').hidden=confirm.hidden=$('#recover-warning').hidden=false
    report(q)
    status('preview','可从 '+kept+' 章恢复至 '+total+' 章',
      'QuickTime 剩 '+kept+' 章，Nero 目录保留了 '+total+' 章。')
  }
  async function generate(file,q,parts,verify,current) {
    if (!current() || dialog.dataset.result!=='preview') return
    confirm.hidden=$('#recover-warning').hidden=true
    confirm.onclick=null
    status('writing','正在生成副本…','正在逐段核对写入范围与未改动的字节。')
    try {
      const plan={parts,output_size:q.planned.output_size}
      const copy=await rebuildCopy(file,plan,current,pct=>{
        if (current()) $('#recover-status').textContent='正在核对副本字节 · '+pct+'%'
      })
      if (!current()) return
      status('checking','正在回读副本…','重新解析两套章节，逐包核对 AAC 音频与播放时间线。')
      let audit
      await feedRanges(copy,inspect_file(copy.size,h=>{audit=h}),current)
      if (!current()) return
      const verdict=await checkAudio(file,copy,open_aac,current)
      if (!current()) return
      if (!audit || verdict.status!=='equal') throw Error('副本音频或结构校验未通过。')
      const error=verify(audit,verdict.packets)
      if (error) throw Error(error)
      report(q,verdict)
      const dot=file.name.lastIndexOf('.')
      save.download=file.name.slice(0,dot)+'-已找回'+file.name.slice(dot)
      offer(save,copy)
      status('verified','已恢复 '+q.boundaries.length+' 章，副本核验通过',
        number(verdict.packets)+' 个 AAC 包逐包一致，两套章节回读通过。请另存为新文件。')
    } catch (e) {
      if (!current()) return
      release(save)
      status('failed','未通过校验，已阻止下载副本',e.message)
    }
  }
  async function open(file=null) {
    reset()
    if (!dialog.open) dialog.showModal()
    dialog.scrollTop=0
    const key=revision, current=()=>key===revision && dialog.open
    const demo=file===null
    $('#recover-demo').hidden=demo
    $('#recover-file').textContent=demo?'潮汐手记 · 内置样本':file.name
    $('#recover-source').textContent=demo?'22 分钟合成静音 · 可拖入自己的 M4B':'仅本地处理 · 可拖入另一份文件'
    status('loading','正在核查同一文件里的两套章节…','')
    try {
      if (demo) {
        file=new File([Uint8Array.from(atob(fixtures.recovery),c=>c.charCodeAt(0))],
          '潮汐手记.m4b',{type:'audio/mp4'})
        offer(sample,file)
      }
      if (!supported.test(file.name)) throw Error('请选用含单条 AAC 音轨的 M4B、M4A 或 MP4。')
      const parts=[]
      let verify
      const next=open_nero_recovery(file.size,(at,count,bytes)=>parts.push({at,count,bytes}),
        check=>{verify=check})
      const q=await feedRanges(file,next,current)
      if (!current()) return
      preview(q)
      confirm.onclick=()=>generate(file,q,parts,verify,current)
    } catch (e) {
      if (!current()) return
      status('failed','无法仅凭这份文件找回章节',e.message)
    }
  }
  $('#try-recover').onclick=$('#recover-demo').onclick=()=>open()
  $('#recover-close').onclick=()=>dialog.close()
  dialog.onclose=()=>{if (!dialog.open) reset()}
  $('#recover-pick').onclick=()=>input.click()
  input.onchange=()=>{if (dialog.open && input.files[0]) open(input.files[0])}
  dialog.ondragover=e=>e.preventDefault()
  dialog.ondrop=e=>{
    e.preventDefault()
    const files=e.dataTransfer.files
    if (files.length===1) return open(files[0])
    reset()
    $('#recover-demo').hidden=false
    status('failed','请只拖入一份有声书','找回章节只需待修文件本身。')
  }
  return open
}
