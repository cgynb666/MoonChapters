import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync, existsSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const fixture = name => fileURLToPath(new URL('examples/' + name,import.meta.url))
const cli = fileURLToPath(new URL('chapters.mjs',import.meta.url))
function sandbox(t) {
  const cwd = mkdtempSync(join(tmpdir(),'MoonChapters 测试 '))
  t.after(()=>rmSync(cwd,{recursive:true,force:true}))
  return {
    file:join(cwd,'新 章节.ffmeta'),
    run(status,...args) {
      const r = spawnSync(process.execPath,[cli,...args],{encoding:'utf8',cwd})
      assert.equal(r.status,status,r.stderr || r.stdout)
      return r.stderr || r.stdout
    }
  }
}

test('两段课程与参考章节表逐字一致，禁止覆盖已存在文件',t=>{
  const {file,run} = sandbox(t)
  const args = ['export','cue',fixture('两段课程.cue'),file,'--frames']
  run(0,...args,'76,149')
  run(2,...args,'100,125')
  assert.equal(readFileSync(file,'utf8'),readFileSync(fixture('预期.ffmeta'),'utf8').replaceAll('\r\n','\n'))
})

test('导出目录后可直接核对，原稿与既有文件保持不变',t=>{
  const {file,run} = sandbox(t)
  const toc = fixture('课程目录.txt')
  run(0,'export','toc',toc,file,'--seconds','210')
  assert.match(run(0,'check',toc,file),/正常 4 节/)
  const original = readFileSync(file)
  run(2,'export','toc',toc,file,'--seconds','300')
  assert.deepEqual(readFileSync(file),original)
})

test('缺少文件时长、越界和参数错误均不生成文件',t=>{
  const {file,run} = sandbox(t)
  const cue = ['export','cue',fixture('两段课程.cue'),file,'--frames']
  assert.match(run(2,...cue,'?,149'),/全局起点未知/)
  assert.match(run(2,...cue,'76'),/末章终点未知/)
  for (const frames of ['0,10','1,-1','1,1,1','1,','1,0','NaN']) run(2,...cue,frames)
  for (const seconds of ['180','179','1.5','-1']) run(2,'export','toc',fixture('课程目录.txt'),file,'--seconds',seconds)
  run(2,'export','toc',fixture('课程目录.txt'),file,'--frames','200')
  assert.equal(existsSync(file),false)
})

test('同一输入输出路径不能改写原稿', t=>{
  const {file,run} = sandbox(t)
  writeFileSync(file,'00:00 一章')
  run(2,'export','toc',file,file,'--seconds','1')
  assert.equal(readFileSync(file,'utf8'),'00:00 一章')
})

test('阻止 FFmpeg 将下一章误读为行尾反斜杠的续行',t=>{
  const {file,run} = sandbox(t)
  const input = file+'.txt'
  for (const suffix of ['\\','\\\\']) {
    writeFileSync(input,'00:00 第一章'+suffix+'\n00:01 第二章')
    assert.match(run(2,'export','toc',input,file,'--seconds','2'),/第 1 行标题以反斜杠结尾/)
    assert.equal(existsSync(file),false)
  }
})
