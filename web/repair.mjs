
// Both repair paths generate new copies. Blob slices retain the immutable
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

// Verify the finished Blob against the plan, including all untouched ranges.
// Output offsets differ from input offsets when the timeline changes size.
export async function rebuildCopy(file, plan, current, progress) {
  const parts=[], spans=[]
  let pos=0, written=0
  function gap(end) {
    if (pos<end) {
      parts.push(file.slice(pos,end))
      spans.push({source:pos,length:end-pos})
    }
  }
  for (const {at,count,bytes} of plan.parts) {
    if (!Number.isSafeInteger(at) || !Number.isSafeInteger(count) ||
        at<pos || count<0 || at+count>file.size || !bytes.length)
      throw Error('重建范围不正确。')
    gap(at)
    parts.push(bytes)
    spans.push({bytes,length:bytes.length})
    pos=at+count
  }
  gap(file.size)
  const copy=new Blob(parts,{type:file.type})
  if (copy.size!==plan.output_size) throw Error('副本大小与重建计划不符。')
  for (const {bytes,source,length} of spans) {
    for (let i=0;i<length;i+=4194304) {
      const n=Math.min(4194304,length-i)
      const [a,b]=await Promise.all([
        bytes ? bytes.subarray(i,i+n) : read(file,source+i,source+i+n),
        read(copy,written,written+n)
      ])
      if (!current()) return
      for (let j=0;j<n;j++) if (a[j]!==b[j]) throw Error('副本与重建计划不符，已阻止下载。')
      written+=n
      progress(Math.floor(written*100/copy.size))
    }
  }
  return copy
}

// Both the editor and the offline exercise use the same MoonBit range protocol.
export async function checkAudio(a,b,open_aac,current) {
  const files=[a,b]
  const feed=open_aac(a.size,b.size)
  let q=JSON.parse(feed(-1,-1,new Uint8Array()))
  while (!q.status) {
    const bytes=await read(files[q.side],q.offset,q.offset+q.length)
    if (!current()) return
    q=JSON.parse(feed(q.side,q.offset,bytes))
  }
  return q
}

export function audioDifference(q, hint='请检查原件是否选错或重新编码过。') {
  const reasons={volume:'轨音量',configuration:'解码配置或声道字段',presentation:'播放时间线',
    count:'包数',duration:'包时长',size:'包大小',payload:'包内容'}
  const at=q.packet?'第 '+q.packet+' 包，':''
  return '两份 AAC 不一致（'+at+(reasons[q.reason]||'编码音频')+'不同）。'+hint
}

export function createRepair({$, add, clock, slots, active, open_aac, open_repair, open_rebuild, open_toc, writing, directory, reading, inspect_file, feedRanges}) {
  const panel=$('#repair'), basis=$('#repair-basis'), preview=$('#repair-preview')
  const summary=$('#repair-summary')
  const status=$('#repair-status'), rows=$('#repair-rows'), apply=$('#repair-apply')
  const save=$('#repair-save'), stop=$('#repair-stop')
  let version=0, plan, copy
  function reset(clear=true) {
    version++
    plan=copy=null
    summary.replaceChildren()
    rows.replaceChildren()
    rows.scrollTop=0
    save.hidden=apply.hidden=stop.hidden=true
    status.textContent=''
    if (clear) basis.value=''
    const [a,b]=slots
    if (writing()) {
      panel.hidden=false
      preview.disabled=!b?.audit || !directory.value.trim() || reading()
      return
    }
    panel.hidden=!b?.audit?.quicktime.length || !!a?.pending
    basis.querySelector('[value=original]').disabled=!a?.audit
    basis.querySelector('[value=rebuild]').disabled=!a?.audit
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
  async function verifyReference(a,b,result,current) {
    if (result.requires_aac===false) {
      add(summary,'p','rebuild-count','含视频或多轨，未核验音画内容。请人工确认两份文件是同一剪辑版本。')
      return
    }
    if (result.requires_aac!==true) throw Error('无法确认参考文件核验要求，请重新选择。')
    busy('正在逐包核对两份 AAC 音频…')
    const q=await checkAudio(a.file,b.file,open_aac,current)
    if (!current()) return
    if (q.status==='different') throw Error(audioDifference(q))
    if (q.status!=='equal') throw Error('无法核验参考音频，已停止。'+q.reason)
    add(summary,'p','rebuild-count','已核对 '+q.packets+' 个 AAC 包、轨音量和时间线。请另行确认章节内容。')
  }
  basis.onchange=()=>reset(false)
  stop.onclick=()=>reset(false)
  preview.onclick=async()=>{
    reset(false)
    const [a,b]=slots, key=version
    const current=()=>active() && key===version
    busy('正在核实标题和音视频数据的位置…')
    try {
      const textMode=writing()
      if (textMode || basis.value==='rebuild') {
        const parts=[]
        const open=textMode ? open_toc : open_rebuild
        const next=open(b.file.size,textMode ? directory.value : a.handle,
          (at,count,bytes)=>parts.push({at,count,bytes}),verify=>{if(current()) plan={verify,parts}})
        const result=await feedRanges(b.file,next,current)
        if (!current()) return
        if (!textMode) await verifyReference(a,b,result,current)
        if (!current()) return
        plan.output_size=result.output_size
        const old=b.audit.quicktime, target=result.quicktime
        const time=value=>{
          const [n,d]=value.split('/').map(BigInt)
          if (d===1n) return n+' 秒'
          const approx=n*1000n%d ? '约 ' : ''
          return approx+clock(value)+'（'+value+' 秒）'
        }
        const display=e=>e ? time(e.start)+' 至 '+time(e.end)+' · '+e.title : '—'
        add(summary,'p','rebuild-count','成片 '+old.length+' 章 → 副本 '+target.length+' 章 · '+b.file.size.toLocaleString()+' → '+result.output_size.toLocaleString()+' 字节')
        if (result.previous_hz!==result.chapter_hz) add(summary,'p','rebuild-count','仅调整章节时基，'+result.previous_hz+' Hz → '+result.chapter_hz+' Hz。QuickTime 边界精确保留。再次重封装可能丢章，请复核输出文件。')
        if (result.new_track) add(summary,'p','rebuild-count','成片没有章节，将新增 QuickTime 章节轨。')
        if (result.chapter_regions>1) add(summary,'p','rebuild-count','章节分散在 '+result.chapter_regions+' 段。副本将清零前面的旧章节区，在最后一段集中写入。')
        if (result.extended_tail) add(summary,'p','rebuild-count','章节轨将延长到片尾，音视频时长不变。')
        for (let i=0;i<Math.max(old.length,target.length);i++) {
          const line=add(rows,'div','audit-line','')
          const before=display(old[i]),after=display(target[i])
          add(line,'strong',before===after?'':'diff-warning','第 '+(i+1)+' 章')
          add(line,'bdi','','成片 · '+before)
          add(line,'bdi','','副本 · '+after)
        }
        if (result.nero) {
          const before=b.audit.nero
          const label=e=>e ? e.start.replace(/\/1$/,'')+' 秒 · '+e.title : '—'
          for (let i=0;i<Math.max(before.length,result.nero.length);i++) {
            const a=before[i], b=result.nero[i]
            if (a && b && a.title===b.title && a.start===b.start) continue
            const line=add(rows,'div','audit-line','')
            add(line,'strong','diff-warning','Nero 第 '+(i+1)+' 章')
            add(line,'bdi','','成片 · '+label(a))
            add(line,'bdi','','副本 · '+label(b))
          }
        }
        const tables=result.nero?'QuickTime 和 Nero':'QuickTime'
        status.textContent=textMode ?
          '按左侧目录写入 '+tables+' 章节。末章结束于 '+time(target.at(-1).end)+'。请确认预览，校验完成后可下载副本。' :
          '共 '+rows.childElementCount+' 行，按序号列出 QuickTime 各章及已有 Nero 表的改动。标题按预览写入，去除首尾空白。将用原件的完整时间轴替换成片的 '+tables+' 章节。请确认是同一剪辑版本，生成后将完整读取并校验。'
        if (b.file.size>1024**3) {
          status.textContent+=' 成片超过 1 GiB，校验读取量约为文件大小的两倍。建议使用原生命令行 media_batch '+(textMode?'--write-toc':'--rebuild')+'。'
        }
        stop.hidden=true
        apply.hidden=false
        return
      }
      const next=open_repair(b.file.size,basis.value,a?.handle || b.handle,
        (replace,verify)=>{if (current()) plan={replace,verify}})
      const result=await feedRanges(b.file,next,current)
      if (!current()) return
      if (basis.value==='original') await verifyReference(a,b,result,current)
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
    if (apply.hidden || !plan || !active()) return
    const key=version, file=slots[1].file
    const current=()=>active() && key===version
    busy('正在生成独立副本…')
    try {
      const generate=plan.parts ? rebuildCopy : copyAndCheck
      const blob=await generate(file,plan,current,n=>{status.textContent='正在核对副本字节 · '+n+'%'})
      if (!current()) return
      let audit
      await feedRanges(blob,inspect_file(blob.size,h=>{audit=h}),current)
      if (!current()) return
      const error=plan.verify(audit)
      if (error) throw Error(error)
      copy=blob
      status.textContent=plan.parts ? '校验通过。副本章节与重建计划一致，播放时长及其余数据区字节未变。' : '校验通过。标题与预览一致，章节时间和标题范围外的所有字节均未改变。'
      stop.hidden=true
      save.hidden=false
    } catch (err) { if (current()) failed(err) }
  }
  save.onclick=()=>{
    if (!copy || !active()) return
    const link=document.createElement('a')
    link.download=slots[1].name.replace(/(\.[^.]+)$/, writing()?'-章节副本$1':'-修复副本$1')
    link.href=URL.createObjectURL(copy)
    link.click()
    setTimeout(()=>URL.revokeObjectURL(link.href),60000)
  }
  return reset
}
