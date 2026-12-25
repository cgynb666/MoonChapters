import test from 'node:test'
import assert from 'node:assert/strict'
import { probe } from '../_build/js/release/build/probe_js/probe_js.js'

const empty = new Uint8Array()
const header = Uint8Array.of(0, 0, 0, 8, 102, 114, 101, 101)

test('probe rejects fractional and unsafe size values before conversion', () => {
  for (const size of [16.7, -5, Infinity, NaN, 2 ** 53]) {
    assert.ok(JSON.parse(probe(size)(-1, empty)).error)
  }
})

test('only the initial empty request can use -1 and failed reads stay invalid', () => {
  for (const offset of [-1, -0.1, 0.2, NaN, Infinity, 2 ** 53]) {
    const next = probe(16)
    assert.deepEqual(JSON.parse(next(-1, empty)), {offset: 0, length: 8})
    assert.ok(JSON.parse(next(offset, offset === -1 ? empty : header)).error)
    assert.ok(JSON.parse(next(0, header)).error)
  }
})
