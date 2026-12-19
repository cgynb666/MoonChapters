import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { check_json } from './_build/js/release/build/js/js.js'

function run(toc, ff, status) {
  const {stdout,stderr,status:code} = spawnSync(process.execPath, [
    fileURLToPath(new URL('chapters.mjs',import.meta.url)), 'check', toc+'.txt', ff+'.ffmeta', '--json'
  ], {cwd:new URL('examples/',import.meta.url),encoding:'utf8'})
  assert.equal(code,status,stderr || stdout)
  return JSON.parse(stdout)
}

test('缺章后正确对齐，60.4 秒正常', () => {
  const r=run('课程目录','发布前章节表',1)
  assert.deepEqual(r.missing,[{line:3,title:'练习'}])
  assert.deepEqual(r.groups.map(g=>g.kind),['OK','OK','SHIFT'])
  assert.deepEqual(r.groups[2].candidates,[{title:'总结',toc_line:4,ff_line:12,delta_s:'5'}])
})

test('仅剩一个同名章时保留两种解释', () => {
  const r=run('同名目录','同名章节',1)
  assert.deepEqual(r.groups.map(g=>g.kind),['OK','AMBIGUOUS','OK'])
  assert.deepEqual(r.groups[1].candidates.map(c=>[c.toc_line,c.ff_line,c.delta_s]),[[2,7,'60'],[3,7,'-60']])
  assert.deepEqual(r.missing,[])
  assert.equal(r.unmatched_toc,1)
})

test('完整同名序列全部正常', () => {
  const r=run('同名目录','同名完整章节',0)
  assert.deepEqual(r.groups.map(g=>g.kind),Array(4).fill('OK'))
})
test('无法读取文件时返回错误',()=>assert.ok(run('不存在','同名章节',2).error))
test('半秒舍入选项传入编译后的核心',()=>{
  const ff=';FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/2\nSTART=1\nEND=2\ntitle=A'
  const compare=nearest=>JSON.parse(check_json('00:01 A',ff,nearest)).groups[0].kind
  assert.equal(compare(false),'SHIFT')
  assert.equal(compare(true),'OK')
})

// Enumerate every increasing list of equal-title pairs, without using LCS.
function oracle(a,b) {
  let best = 0, ranks = []
  function visit(i,j,pairs) {
    if (pairs.length > best) {
      best = pairs.length
      ranks = pairs.map(()=>new Set())
    }
    if (pairs.length === best) pairs.forEach((p,k)=>ranks[k].add(p))
    for (let x=i;x<a.length;x++) for (let y=j;y<b.length;y++)
      if (a[x]===b[y]) visit(x+1,y+1,[...pairs,(x+1)+'/'+(2+4*y)])
  }
  visit(0,0,[])
  return ranks.map(s=>[...s].sort())
}

test('穷举两种标题各 1 至 5 章的 3844 种组合，逐个比对每一位置的全部候选',()=>{
  const words = Array.from({length:62},(_,k)=>[...(k+2).toString(2).slice(1)])
  for (const a of words) for (const b of words) {
    const toc = a.map((t,i)=>'00:0'+i+' '+t).join('\n')
    const ff = ';FFMETADATA1\n'+b.map((t,j)=>'[CHAPTER]\nSTART='+j+'\nEND='+(j+1)+'\ntitle='+t).join('\n')
    const r = JSON.parse(check_json(toc,ff,false))
    assert.deepEqual(r.groups.map(g=>g.candidates.map(c=>c.toc_line+'/'+c.ff_line).sort()),oracle(a,b))
  }
})
