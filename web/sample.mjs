// Keep the walkthrough separate from all user files, editors and downloads.
// The only embedded inputs are the faulty movie and a plain-text outline.
export function setupSample({$,add,fixtures,readMedia,open_audit_media,feedRanges,
                             inspect_file,open_toc,rebuildCopy,clock}) {
  const dialog=$('#tour'), film=$('#tour-film'), rows=$('#tour-rows')
  const status=$('#tour-status'), proof=$('#tour-proof'), save=$('#tour-copy')
  const metrics=$('#tour-counters'), position=$('#tour-position'), player=$('#tour-player')
  const source=$('#tour-original'), text=$('#tour-txt')
  let generation=0, urls=[]

  function link(anchor,blob) {
    const url=URL.createObjectURL(blob)
    urls.push(url)
    anchor.href=url
    anchor.hidden=false
    return url
  }
  function clear() {
    generation++
    film.onerror=null
    film.pause()
    film.removeAttribute('src')
    film.load()
    for (const url of urls) URL.revokeObjectURL(url)
    urls=[]
    for (const a of [source,text,save]) {
      a.removeAttribute('href')
      a.hidden=true
    }
    rows.replaceChildren()
    metrics.replaceChildren()
    proof.textContent=position.textContent=status.textContent=''
    dialog.removeAttribute('data-result')
  }
  function jump(cell,entry,label) {
    const stamp=clock(entry.start)
    const button=add(cell,'button','',stamp)
    button.setAttribute('aria-label',label+' '+entry.title+' '+stamp)
    button.onclick=()=>{
      const [n,d]=entry.start.split('/').map(Number)
      film.pause()
      film.currentTime=n/d
      position.textContent='已定位到 '+stamp+' · '+entry.title+'（'+label+'）'
    }
  }
  function compare(before,report,after) {
    const shifts=report.groups.filter(g=>g.kind==='SHIFT')
    add(metrics,'span','',report.missing.length+' 处漏章')
    add(metrics,'span','',shifts.length+' 处偏移')
    const matched=new Map(report.groups.map(g=>[g.candidates[0].toc_line,g]))
    for (const chapter of after.quicktime) {
      const row=add(rows,'tr','','')
      const group=matched.get(chapter.chapter)
      const name=add(row,'th','',chapter.title)
      name.scope='row'
      const from=add(row,'td','','')
      const to=add(row,'td','','')
      if (!group) {
        add(from,'span','tour-issue','缺失')
      } else {
        const pair=group.candidates[0]
        jump(from,before.quicktime[pair.ff_line-1],'修复前')
        if (group.kind==='SHIFT') {
          const delta=pair.delta_s
          add(name,'small','tour-issue',delta.startsWith('-')?'早 '+delta.slice(1)+' 秒':'晚 '+delta+' 秒')
        }
      }
      jump(to,chapter,'修复后')
      if (group?.kind!=='OK') row.className='tour-changed'
    }
  }
  async function start() {
    clear()
    const key=generation
    const current=()=>generation===key && dialog.open
    status.textContent='正在读取样片并核对目录…'
    player.textContent='12 秒静音样片 · 点击表格中的时间可定位画面'
    dialog.showModal()
    dialog.scrollTop=0
    try {
      const file=new Blob([Uint8Array.from(atob(fixtures.film),c=>c.charCodeAt(0))],{type:'video/mp4'})
      film.onerror=()=>{
        if (current()) player.textContent='浏览器无法播放此样片，仍可下载后在本机查看。'
      }
      film.src=link(source,file)
      link(text,new Blob([fixtures.outline+'\n'],{type:'text/plain;charset=utf-8'}))
      const original=await readMedia(file,open_audit_media,current)
      if (!current()) return
      if (original.error) throw Error(original.error)
      const report=JSON.parse(original.check(fixtures.outline,false))
      if (report.error) throw Error(report.error)
      // This small table represents only definite matches and missing entries.
      if (report.extra.length || report.title_conflicts.length ||
          report.groups.some(g=>g.kind==='AMBIGUOUS' || g.candidates.length!==1))
        throw Error('内置样片存在无法唯一配对的记录。')
      const parts=[]
      let verify
      const next=open_toc(file.size,fixtures.outline,
        (at,count,bytes)=>parts.push({at,count,bytes}),check=>{verify=check})
      const plan=await feedRanges(file,next,current)
      if (!current()) return
      const copy=await rebuildCopy(file,{parts,output_size:plan.output_size},current,
        n=>{if (current()) status.textContent='正在核对副本字节 · '+n+'%'})
      if (!current()) return
      let audit
      await feedRanges(copy,inspect_file(copy.size,h=>{audit=h}),current)
      if (!current()) return
      const error=verify(audit)
      if (error) throw Error(error)
      const reread=await readMedia(copy,open_audit_media,current)
      if (!current()) return
      if (reread.error) throw Error(reread.error)
      const result=JSON.parse(reread.check(fixtures.outline,false))
      if (result.error || result.missing.length || result.extra.length ||
          result.title_conflicts.length || result.groups.length!==plan.quicktime.length ||
          result.groups.some(g=>g.kind!=='OK' || g.candidates[0].delta_s!=='0'))
        throw Error('副本与目录不一致。')
      compare(original.audit,report,reread.audit)
      status.textContent='校验通过 · '+result.groups.length+' 章与目录一致'
      proof.textContent='副本已回读。音视频数据逐字节核对一致，未重新编码。'
      link(save,copy)
      dialog.dataset.result='verified'
    } catch (e) {
      if (!current()) return
      rows.replaceChildren()
      metrics.replaceChildren()
      dialog.dataset.result='failed'
      status.textContent='体验未完成，已停止生成副本'
      proof.textContent=e.message
    }
  }
  $('#try-sample').onclick=start
  $('#tour-close').onclick=()=>dialog.close()
  dialog.onclose=()=>{if (!dialog.open) clear()}
}
