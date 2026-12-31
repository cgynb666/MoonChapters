// Optional external readback. Copy this file into a temporary npm project
// beside node_modules. See docs/media.md. Never loaded by the application.
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { join } from 'node:path'
import { parseFile } from 'music-metadata'
import { TagLib } from 'taglib-wasm'

const [dir] = process.argv.slice(2)
assert(dir, 'Expected the output directory of verify_write.py --capture')
const taglib = await TagLib.initialize()
for (const name of ['out-0.m4b', 'out-1.mp4', 'out-2.mp4', 'out-3.m4b']) {
  const path = join(dir, name)
  const expected = name === 'out-3.m4b'
    ? ['<b>Test</b>', '总结']
    : ['开场 #1=A;B\\', '练习😀', '练习😀']
  const { chapters } = JSON.parse(execFileSync('ffprobe', [
    '-v', 'error', '-show_chapters', '-of', 'json', '-i', path
  ], { encoding: 'utf8' }))
  const metadata = await parseFile(path, { includeChapters: true, skipCovers: true })
  const mm = metadata.common.chapters ?? []
  using file = await taglib.open(path)
  const rows = file.getChapters()
  for (const titles of [chapters.map(x => x.tags.title), mm.map(x => x.title), rows.map(x => x.title)]) {
    assert.deepEqual(titles, expected, name)
  }
  for (const [i, row] of rows.entries()) {
    assert.equal(row.source, 'quicktime', name)
    assert.equal(row.startTimeMs, i * 1000, name)
    assert.equal(mm[i].start / mm[i].timeScale, i, name)
    assert.equal(Number(chapters[i].start_time), i, name)
  }
  // Last end times may include an AAC delay in one reader. Do not use
  // that estimate as the end of a QuickTime sample.
  console.log(JSON.stringify({
    file: name, chapters: rows.length, titlesAndStartsMatch: true,
    lastEndMs: {
      ffprobe: Number(chapters.at(-1).end_time) * 1000,
      musicMetadata: mm.at(-1).end * 1000 / mm.at(-1).timeScale,
      taglib: rows.at(-1).endTimeMs
    }
  }))
}
