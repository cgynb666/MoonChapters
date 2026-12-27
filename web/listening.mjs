// Local, immutable fixtures. No handles, plan or download are shared with the editor.
export function setupListening({$,add,fixtures,inspect_file,feedRanges,open_rebuild,
                                open_aac,checkAudio,audioDifference,rebuildCopy,clock}) {
  const dialog=$('#listen'), status=$('#listen-status'), detail=$('#listen-detail')
  const save=$('#listen-save'), rows=$('#listen-chapters')
  const choices=[$('#listen-a'),$('#listen-b')]
  const links=[...dialog.querySelectorAll('a[download]')]
  let generation=0, inputs=[]

  function revoke(a) {
    if (a.hasAttribute('href')) URL.revokeObjectURL(a.href)
    a.removeAttribute('href')
    a.hidden=true
  }
  function link(a,file) {
    a.href=URL.createObjectURL(file)
    a.hidden=false
  }
  function show(state,heading,note='') {
    dialog.dataset.result=state
    status.textContent=heading
    detail.textContent=note
  }
  function clear() {
    generation++
    inputs=[]
    for (const a of links) revoke(a)
    rows.replaceChildren()
    $('#listen-meta').textContent=''
    for (const button of choices) {
      button.disabled=true
      button.setAttribute('aria-pressed','false')
      button.querySelector('small').textContent=''
    }
    show('idle','')
  }
  async function inspect(file,current) {
    let handle
    const result=await feedRanges(file,inspect_file(file.size,h=>{handle=h}),current)
    if (current()) return {file,handle,audit:result.audit}
  }
  async function start() {
    clear()
    const key=generation, current=()=>key===generation && dialog.open
    dialog.showModal()
    dialog.scrollTop=0
    show('loading','正在读取三份文件的章节…')
    try {
      const files=fixtures.recordings.map(encoded=>
        new Blob([Uint8Array.from(atob(encoded),c=>c.charCodeAt(0))],{type:'audio/mp4'}))
      const loaded=await Promise.all(files.map(file=>inspect(file,current)))
      if (!current()) return
      inputs=loaded
      for (const [i,{file,audit}] of inputs.entries()) {
        const label=i ? choices[i-1].querySelector('small') : $('#listen-meta')
        label.textContent=clock(audit.playback)+' · '+audit.quicktime.length+' 章'
        link(links[i],file)
      }
      for (const button of choices) button.disabled=false
      show('ready','试一试，先选原件 A','两份原件都能提供章节，但只有一份与待修文件的音频一致。')
    } catch (e) {
      if (current()) {
        clear()
        show('failed','样本读取失败',e.message)
      }
    }
  }
  async function choose(i) {
    const key=++generation, current=()=>key===generation && dialog.open
    revoke(save)
    rows.replaceChildren()
    choices.forEach((button,n)=>button.setAttribute('aria-pressed',String(i===n)))
    const target=inputs[0], ref=inputs[i+1], name='原件 '+(i?'B':'A')
    show('checking','正在逐包核对'+name+'…')
    try {
      const q=await checkAudio(ref.file,target.file,open_aac,current)
      if (!current()) return
      if (q.status==='different') {
        show('blocked',name+' 与待修音频不同，已拦截',audioDifference(q,'同样长的录音也可能选错。试试另一份原件。'))
        return
      }
      if (q.status!=='equal') throw Error('无法核验参考音频。'+q.reason)
      show('writing','已核对 '+q.packets+' 个 AAC 包，正在重建章节…')
      const parts=[]
      let verify
      const next=open_rebuild(target.file.size,ref.handle,
        (at,count,bytes)=>parts.push({at,count,bytes}),check=>{verify=check})
      const plan=await feedRanges(target.file,next,current)
      if (!current()) return
      const copy=await rebuildCopy(target.file,{parts,output_size:plan.output_size},current,()=>{})
      if (!current()) return
      const after=await inspect(copy,current)
      if (!current()) return
      const error=verify(after.handle)
      if (error) throw Error(error)
      const reread=await checkAudio(target.file,copy,open_aac,current)
      if (!current()) return
      if (reread.status!=='equal' || reread.packets!==q.packets)
        throw Error('副本音频回读未通过。')
      const chapters=after.audit.quicktime
      for (const entry of chapters) {
        const li=add(rows,'li','','')
        add(li,'time','',clock(entry.start))
        add(li,'span','',entry.title)
      }
      const hz=value=>Number(value).toLocaleString('zh-CN')
      show('verified',name+' 核验通过 · '+target.audit.quicktime.length+' 章 → '+chapters.length+' 章',
        '回读 '+reread.packets+' 个 AAC 包，内容与时间线一致。章节时基 '+
        hz(plan.previous_hz)+' → '+hz(plan.chapter_hz)+' Hz。')
      link(save,copy)
    } catch (e) {
      if (!current()) return
      rows.replaceChildren()
      show('failed','未能完成校验，已停止生成副本',e.message)
    }
  }
  choices.forEach((button,i)=>button.onclick=()=>choose(i))
  $('#try-listen').onclick=start
  $('#listen-close').onclick=()=>dialog.close()
  dialog.onclose=()=>{if (!dialog.open) clear()}
}
