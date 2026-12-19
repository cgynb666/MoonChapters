#!/usr/bin/env node
import { readFileSync } from 'node:fs'
import { check_json, check_text } from './_build/js/release/build/js/js.js'

const usage = 'node chapters.mjs check 目录.txt 章节表.ffmeta [--nearest] [--json]'
const read = path => new TextDecoder('utf-8', { fatal: true }).decode(readFileSync(path))
function main(args) {
  const json = args.includes('--json')
  try {
    if (args.length === 1 && args[0] === '--help') { console.log(usage); return 0 }
    const [command,toc,ff,...opts] = args
    if (command !== 'check' || !toc || !ff || opts.some(x => !['--nearest','--json'].includes(x)))
      throw Error(usage)
    const r = JSON.parse((json ? check_json : check_text)(read(toc),read(ff),opts.includes('--nearest')))
    if (r.error) throw Error(r.error)
    console.log(json ? JSON.stringify(r,null,2) : r.text)
    if (!json) return r.issue ? 1 : 0
    return r.unmatched_toc || r.unmatched_ff || r.groups.some(g => g.kind !== 'OK') ? 1 : 0
  } catch (err) {
    if (json) console.log(JSON.stringify({error:err.message}))
    else console.error('无法核对  ' + err.message)
    return 2
  }
}
process.exitCode = main(process.argv.slice(2))
