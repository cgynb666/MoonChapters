// Only fulfill the exact ranges requested by MoonBit. The matcher captures
// typed entries so a new TOC or rounding rule requires no file access.
export async function readMedia(file, open, active) {
  let check, draft
  const next = open(file.size, match => { check = match }, render => { draft = render })
  const reply = await feedRanges(file,next,active)
  if (!reply) return
  return imported(reply,check,draft)
}

export async function feedRanges(file,next,active) {
  let reply = JSON.parse(next(-1, new Uint8Array()))
  let bytes = 0, reads = 0
  while ('offset' in reply) {
    const {offset, length} = reply
    if (!Number.isSafeInteger(offset) || !Number.isSafeInteger(length) ||
        offset < 0 || length < 1 || length > file.size - offset ||
        ++reads > 4100 || (bytes += length) > 35 * 1024 * 1024)
      throw Error('读取范围或读取量超出限制。')
    const data = await file.slice(offset, offset + length).arrayBuffer()
    if (!active()) return
    if (data.byteLength !== length) throw Error('文件读取不完整，请重新选择。')
    reply = JSON.parse(next(offset, new Uint8Array(data)))
  }
  if (reply.error) throw Error(reply.error)
  return reply
}

function imported(reply,check,draft) {
  const {audit, info} = reply
  if (audit.source === 'none') throw Error('未找到内嵌章节。请确认成片是否写入了章节。')
  if (!info) {
    const error = audit.zero_qt.length || audit.nonincreasing_nero.length
      ? '章节时间异常，已保留可读记录。'
      : audit.source === 'nero-only' ? '只有 Nero 章节，缺少可核对的 QuickTime 章节轨。'
      : 'QuickTime 与 Nero 章节冲突。'
    return {audit, error}
  }
  if (info.source !== 'quicktime' || !check) throw Error('未取得可核对的章节。')
  return {check, draft, info, audit}
}

// Compact display only. Preserve exact fractional seconds for reports.
export function clock(value) {
  const [n,d] = value.split('/').map(BigInt)
  const seconds = n / d
  const pad = v => String(v).padStart(2,'0')
  const h = seconds / 3600n
  const ms = n % d * 1000n / d
  return (h ? pad(h)+':' : '') + pad(seconds / 60n % 60n) + ':' +
    pad(seconds % 60n) + (ms ? '.'+String(ms).padStart(3,'0') : '')
}

export function tailNote({playback, tail_delta:delta}) {
  if (!playback || !delta) return {warn:true,text:'无法确认播放时长，末章终点未核对。'}
  const duration = '播放时长 '+clock(playback)+'，'
  const [n,d] = delta.split('/').map(BigInt)
  if (n === 0n) return {warn:false,text:duration+'末章终点与片尾一致。'}
  const amount = String(n < 0n ? -n : n) + (d === 1n ? '' : '/'+d)
  return {warn:true,text:duration+(n > 0n ? '末章超出片尾 ' : '末章提前结束，距片尾 ')+amount+' 秒。'}
}
