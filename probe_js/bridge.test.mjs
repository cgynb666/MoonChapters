import test from 'node:test'
import assert from 'node:assert/strict'
import { probe, open_aac } from '../_build/js/release/build/probe_js/probe_js.js'
import { readFileSync } from 'node:fs'
import { open_repair, open_nero_recovery } from '../_build/js/release/build/js/js.js'

const empty = new Uint8Array()
const header = Uint8Array.of(0, 0, 0, 8, 102, 114, 101, 101)

test('AAC bridge rejects unsafe sizes, wrong side, offsets, short reads and restarts', () => {
  for (const size of [NaN, 1.5, Infinity, 2 ** 53, 7]) {
    assert.equal(JSON.parse(open_aac(64, size)(-1, -1, empty)).status, 'unverifiable')
  }
  for (const [side, at, bytes] of [[1,0,header],[0,0.5,header],[0,0,empty],[-1,-1,empty],[2,0,header]]) {
    const next = open_aac(64, 64)
    assert.deepEqual(JSON.parse(next(-1, -1, empty)), {side:0, offset:0, length:8})
    assert.equal(JSON.parse(next(side, at, bytes)).status, 'unverifiable')
    assert.equal(JSON.parse(next(0, 0, header)).status, 'unverifiable')
  }
})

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

function repair(size = 100) {
  return open_repair(size, 'quicktime', null, () => assert.fail('unexpected repair plan'))
}

test('repair validates file length before integer conversion', () => {
  for (const size of [100.5, -1, NaN, Infinity, 2 ** 53]) {
    assert.ok(JSON.parse(repair(size)(-1, empty)).error)
  }
})

test('repair requires the initial sentinel and cannot restart a failed reader', () => {
  for (const [at, bytes] of [[0,header], [0,empty], [-1,header], [NaN,empty]]) {
    const next = repair()
    assert.ok(JSON.parse(next(at, bytes)).error)
    assert.ok(JSON.parse(next(-1, empty)).error)
  }
})

test('invalid repair offsets and short reads permanently stop the stream', () => {
  for (const at of [-1, -0.1, 0.5, NaN, Infinity, 2 ** 53, 1, 0]) {
    const next = repair()
    assert.deepEqual(JSON.parse(next(-1, empty)), {offset: 0, length: 8})
    assert.ok(JSON.parse(next(at, at === 0 || at === -1 ? empty : header)).error)
    assert.ok(JSON.parse(next(0, header)).error)
  }
})

test('single-input recovery owns its ranges even when a JS host recycles a buffer', () => {
  const file = readFileSync(new URL('../web/sample/tide.m4b', import.meta.url))
  const scratch = new Uint8Array(file.length)
  const edits = []
  let verify
  const next = open_nero_recovery(file.length,
    (at,count,bytes)=>edits.push({at,count,bytes}), check=>{ verify=check })
  let q = JSON.parse(next(-1,empty))
  while ('offset' in q) {
    const {offset,length} = q
    scratch.set(file.subarray(offset,offset+length))
    q = JSON.parse(next(offset,scratch.subarray(0,length)))
    scratch.fill(0)
  }
  assert.equal(q.error, undefined)
  assert.deepEqual(q.boundaries.map(x=>x.retained_sample), [null,1,null])
  assert.ok(edits.length >= 3)
  assert.equal(q.expected_packets, 10314)
  for (const count of [NaN, Infinity, 0, 10313, 4.2, 10000001])
    assert.ok(verify(null,count))
  assert.ok(JSON.parse(next(-1,empty)).error)
})
