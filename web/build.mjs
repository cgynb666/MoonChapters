// Build a single HTML document that also opens over file:// without a server.
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
const path = name => new URL(name, import.meta.url)
const read = name => readFileSync(path(name), 'utf8').replaceAll('\r\n', '\n')
const sample = name => read('../examples/' + name).trimEnd()
const fixtures = {
  recovery: readFileSync(path('sample/tide.m4b')).toString('base64'),
  recordings: ['damaged','take-a','take-b'].map(name =>
    readFileSync(path('sample/'+name+'.m4b')).toString('base64')),
  film: readFileSync(path('sample/moon.mp4')).toString('base64'),
  outline: read('sample/moon.txt').trimEnd(),
  toc: sample('课程目录.txt'), ff: sample('发布前章节表.ffmeta'),
  repeated: sample('同名目录.txt'), ambiguous: sample('同名章节.ffmeta'),
  complete: sample('同名完整章节.ffmeta'), cue: sample('两段课程.cue')
}
const core = read('../_build/js/release/build/js/js.js')
const main = read('app.mjs')
  .replace('./recovery.mjs', 'data:text/javascript;base64,' + Buffer.from(read('recovery.mjs')).toString('base64'))
  .replace('./listening.mjs', 'data:text/javascript;base64,' + Buffer.from(read('listening.mjs')).toString('base64'))
  .replace('./sample.mjs', 'data:text/javascript;base64,' + Buffer.from(read('sample.mjs')).toString('base64'))
  .replace('./repair.mjs', 'data:text/javascript;base64,' + Buffer.from(read('repair.mjs')).toString('base64'))
  .replace('./diff.mjs', 'data:text/javascript;base64,' + Buffer.from(read('diff.mjs')).toString('base64'))
  .replace('./media.mjs', 'data:text/javascript;base64,' + Buffer.from(read('media.mjs')).toString('base64'))
  .replace('./core.js', 'data:text/javascript;base64,' + Buffer.from(core).toString('base64'))
  .replace('/*fixtures*/null', () => JSON.stringify(fixtures).replaceAll('<', '\\u003c'))
const document = read('index.html')
  .replace('/*styles*/', () => read('styles.css'))
  .replace('/*module*/', () => main)
  .replace('<!--license-->', () => '<!--\n' + read('../LICENSE') + '-->')
mkdirSync(path('../_build/site/'), { recursive: true })
const out = path('../_build/site/index.html')
writeFileSync(out, document)
console.log(fileURLToPath(out))
