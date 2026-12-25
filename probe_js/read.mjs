// Test host: bound every read to the original file, report I/O separately.
import { openSync, closeSync, fstatSync, readSync } from 'node:fs'
import { probe } from '../_build/js/release/build/probe_js/probe_js.js'

function inspect(path) {
  const fd = openSync(path, 'r')
  try {
    const { size } = fstatSync(fd)
    const next = probe(size)
    let reply = JSON.parse(next(-1, new Uint8Array()))
    let reads = 0, bytes = 0
    while ('offset' in reply) {
      const { offset, length } = reply
      if (!Number.isSafeInteger(offset) || !Number.isSafeInteger(length) ||
          offset < 0 || length < 1 || length > size - offset ||
          ++reads > 4100 || (bytes += length) > 35 * 1024 * 1024)
        throw Error('Invalid range or read budget exceeded')
      const data = new Uint8Array(length)
      const got = readSync(fd, data, 0, length, offset)
      reply = JSON.parse(next(offset, data.subarray(0, got)))
    }
    return { ...reply, reads, bytes, size }
  } finally {
    closeSync(fd)
  }
}

console.log(JSON.stringify(process.argv.slice(2).map(inspect)))
