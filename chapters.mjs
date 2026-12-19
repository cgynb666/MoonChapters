#!/usr/bin/env node
import { readFileSync } from 'node:fs'
import { check_json } from './_build/js/release/build/js/js.js'

const usage = 'node chapters.mjs check 目录.txt 章节表.ffmeta [--nearest] [--json]'
const read = path => new TextDecoder('utf-8', { fatal: true }).decode(readFileSync(path))
const label = title => JSON.stringify(title).slice(1, -1)
function describe(r) {
  const lines = []
  for (const x of r.missing) lines.push(`缺章  目录第 ${x.line} 行「${label(x.title)}」`)
  for (const x of r.extra) lines.push(`多余  章节表第 ${x.line} 行「${label(x.title)}」`)
  for (const {toc,ff} of r.title_conflicts)
    lines.push(`疑似标题冲突  目录第 ${toc.line} 行「${label(toc.title)}」与章节表第 ${ff.line} 行「${label(ff.title)}」显示时间相同`)
  let ok = 0
  for (const {kind,candidates} of r.groups) {
    if (kind === 'OK') { ok++; continue }
    if (kind === 'AMBIGUOUS') lines.push('匹配有歧义，以下候选需人工确认')
    for (const c of candidates) {
      const delta = c.delta_s
      const when = kind === 'SHIFT'
        ? (delta.startsWith('-') ? '早 ' + delta.slice(1) : '晚 ' + delta)
        : '相差 ' + (/^[1-9]/.test(delta) ? '+' : '') + delta
      lines.push(`${kind === 'SHIFT' ? '偏移' : '  候选'}  目录第 ${c.toc_line} 行「${label(c.title)}」 ↔ 章节表第 ${c.ff_line} 行，${when} 秒`)
    }
  }
  lines.push(`正常 ${ok} 节。按标题顺序匹配后，目录未配对 ${r.unmatched_toc} 节，章节表未配对 ${r.unmatched_ff} 节。`)
  return lines.join('\n')
}

function main(args) {
  const json = args.includes('--json')
  try {
    if (args.length === 1 && args[0] === '--help') { console.log(usage); return 0 }
    const [command,toc,ff,...opts] = args
    if (command !== 'check' || !toc || !ff || opts.some(x => !['--nearest','--json'].includes(x)))
      throw Error(usage)
    const r = JSON.parse(check_json(read(toc),read(ff),opts.includes('--nearest')))
    if (r.error) throw Error(r.error)
    console.log(json ? JSON.stringify(r,null,2) : describe(r))
    return r.unmatched_toc || r.unmatched_ff || r.groups.some(g => g.kind !== 'OK') ? 1 : 0
  } catch (err) {
    if (json) console.log(JSON.stringify({error:err.message}))
    else console.error('无法核对  ' + err.message)
    return 2
  }
}
process.exitCode = main(process.argv.slice(2))
