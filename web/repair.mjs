
// Only small title ranges are replaced. Blob slices retain the immutable
// source, and we verify the resulting object before enabling download.
async function read(file, start, end) {
  const data = new Uint8Array(await file.slice(start,end).arrayBuffer())
  if (data.length!==end-start) throw Error('文件读取不完整。')
  return data
}

async function copyAndCheck(file, plan, current, progress) {
  const parts = [], edits = plan.edits, ranges = []
  let pos = 0
  for (const [i,e] of edits.entries()) {
    const end = e.offset+e.length
    if (!Number.isSafeInteger(end) || e.offset<pos || e.length<1 || end>file.size)
      throw Error('标题范围无效。')
    const old = await read(file,e.offset,end)
    if (!current()) return
    let bytes
    const reason = plan.replace(i,old,b=>{bytes=b})
    if (reason || bytes?.length!==e.length) throw Error(reason || '标题长度有误。')
    parts.push(file.slice(pos,e.offset),bytes)
    ranges.push({start:e.offset,end,bytes})
    pos=end
  }
  parts.push(file.slice(pos))
  const copy = new Blob(parts,{type:file.type})
  if (copy.size!==file.size) throw Error('副本大小不符。')
  let k=0
  for (let start=0;start<file.size;start+=4194304) {
    const end=Math.min(file.size,start+4194304)
    const [expected,actual]=await Promise.all([read(file,start,end),read(copy,start,end)])
    if (!current()) return
    while (k<ranges.length && ranges[k].start<end) {
      const r=ranges[k], left=Math.max(start,r.start), right=Math.min(end,r.end)
      expected.set(r.bytes.subarray(left-r.start,right-r.start),left-start)
      if (r.end>end) break
      k++
    }
    for (let j=0;j<actual.length;j++)
      if (expected[j]!==actual[j]) throw Error('副本与预览不符，已阻止下载。')
    progress(Math.floor(100*end/file.size))
  }
  return copy
}

export function createRepair({$, add, slots, active, open_repair, inspect_file, feedRanges}) {
  const panel=$('#repair'), basis=$('#repair-basis'), preview=$('#repair-preview')
  const status=$('#repair-status'), rows=$('#repair-rows'), apply=$('#repair-apply')
  const save=$('#repair-save'), stop=$('#repair-stop')
  let version=0, plan, copy
  function reset(clear=true) {
    version++
    plan=copy=null
    rows.replaceChildren()
    save.hidden=apply.hidden=stop.hidden=true
    status.textContent=''
    if (clear) basis.value=''
    const [a,b]=slots
    panel.hidden=!b?.audit?.quicktime.length || !!a?.pending
    basis.querySelector('[value=original]').disabled=!a?.audit
    basis.querySelector('[value=nero]').disabled=!b?.audit?.nero?.length
    preview.disabled=!basis.value
  }
  function busy(message) {
    status.textContent=message
    stop.hidden=false
    preview.disabled=true
    apply.hidden=true
  }
  function failed(err) {
    reset(false)
    status.textContent=err instanceof DOMException ? '文件读取失败，请重新选择成片。' : err.message
  }
  basis.onchange=()=>reset(false)
  stop.onclick=()=>reset(false)
  preview.onclick=async()=>{
    reset(false)
    const [a,b]=slots, key=version
    const current=()=>active() && key===version
    busy('正在核实标题和音视频数据的位置…')
    try {
      const next=open_repair(b.file.size,basis.value,a?.handle || b.handle,
        (replace,verify)=>{if (current()) plan={replace,verify}})
      const result=await feedRanges(b.file,next,current)
      if (!current()) return
      plan.edits=result.edits
      for (const e of plan.edits) {
        const line=add(rows,'div','audit-line','')
        add(line,'strong','',e.table+' 第 '+e.chapter+' 章')
        add(line,'bdi','','原题 · '+e.old)
        add(line,'bdi','','改为 · '+e.title)
        add(line,'small','','偏移 '+e.offset+' · '+e.length+' 字节')
      }
      const uncertain=basis.value==='original' && (!a?.audit.playback || !b.audit.playback)
      const check=uncertain ? '播放时长未能核对，请先人工确认剪辑版本。' : ''
      status.textContent=check+'共 '+plan.edits.length+' 处。请核实依据和改动，确认后将完整读取成片与副本，逐字节校验。'
      stop.hidden=true
      apply.hidden=false
    } catch (err) { if (current()) failed(err) }
  }
  apply.onclick=async()=>{
    const key=version, file=slots[1].file
    const current=()=>active() && key===version
    busy('正在生成独立副本…')
    try {
      const blob=await copyAndCheck(file,plan,current,n=>{status.textContent='正在核对副本字节 · '+n+'%'})
      if (!current()) return
      let audit
      await feedRanges(blob,inspect_file(blob.size,h=>{audit=h}),current)
      if (!current()) return
      const error=plan.verify(audit)
      if (error) throw Error(error)
      copy=blob
      status.textContent='校验通过。标题与预览一致，章节时间和标题范围外的所有字节均未改变。'
      stop.hidden=true
      save.hidden=false
    } catch (err) { if (current()) failed(err) }
  }
  save.onclick=()=>{
    if (!copy || !active()) return
    const link=document.createElement('a')
    link.download=slots[1].name.replace(/(\.[^.]+)$/, '-修复副本$1')
    link.href=URL.createObjectURL(copy)
    link.click()
    setTimeout(()=>URL.revokeObjectURL(link.href),60000)
  }
  return reset
}
