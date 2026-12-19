#!/usr/bin/env node
import { readFileSync, writeFileSync } from 'node:fs'
import { check_json, check_text, export_json } from './_build/js/release/build/js/js.js'

const usage = 'node chapters.mjs check 目录.txt 章节表.ffmeta [--nearest] [--json]\n' +
  'node chapters.mjs export toc 目录.txt 新文件.ffmeta --seconds 总时长（整数秒、MM:SS 或 HH:MM:SS）\n' +
  'node chapters.mjs export cue 章节.cue 新文件.ffmeta --frames 76,149'
const read = path => new TextDecoder('utf-8', { fatal: true }).decode(readFileSync(path))
function main(args) {
  const json = args.includes('--json')
  try {
    if (args.length === 1 && args[0] === '--help') { console.log(usage); return 0 }
    if (args[0] === 'export') {
      const [,source,input,output,flag,duration] = args
      if (args.length !== 6 || !input || !output ||
          !(source === 'toc' && flag === '--seconds' || source === 'cue' && flag === '--frames'))
        throw Error(usage)
      const r = JSON.parse(export_json(source,read(input),duration))
      if (r.error) throw Error(r.error)
      writeFileSync(output,r.text,{flag:'wx'})
      console.log('已新建章节表  ' + output)
      return 0
    }
    const [command,toc,ff,...opts] = args
    if (command !== 'check' || !toc || !ff || opts.some(x => !['--nearest','--json'].includes(x)))
      throw Error(usage)
    const r = JSON.parse((json ? check_json : check_text)(read(toc),read(ff),opts.includes('--nearest')))
    if (r.error) throw Error(r.error)
    console.log(json ? JSON.stringify(r,null,2) : r.text)
    if (!json) return r.issue ? 1 : 0
    return r.unmatched_toc || r.unmatched_ff || r.groups.some(g => g.kind !== 'OK') ? 1 : 0
  } catch (err) {
    const message = err.code==='EEXIST' ? '输出文件已存在，未覆盖「'+err.path+'」，请换用新文件名。' : err.message
    if (json) console.log(JSON.stringify({error:message}))
    else console.error('操作失败  ' + message)
    return 2
  }
}
process.exitCode = main(process.argv.slice(2))
