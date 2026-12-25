export type StorageMode = 'minio' | 'local' | 'direct'
export type PrecacheTrackState =
  'pending' | 'converting' | 'cached' | 'not-needed' | 'missing' | 'no-space' | 'failed'

export interface AudioCacheStatus {
  transcodingEnabled: boolean
  transcodingAvailable: boolean
  storageMode: StorageMode
  usedBytes: number
  fileCount: number
  freeDiskBytes: number | null
  maxCacheBytes: number
  defaultMaxCacheBytes: number
  usesDefaultMaxCacheBytes: boolean
  minCacheBytes: number
  precacheBudgetBytes: number
  precache: {
    favorites: boolean
    qualities: string[]
    state: string
    listedTracks: number
    favoriteTracks: number
    totalTracks: number
    neededBytes: number
    counts: Partial<Record<PrecacheTrackState, number>>
  }
}

export interface PrecacheTrack {
  trackId: string
  title: string
  artist: string | null
  album: string | null
  listed: boolean
  favoriteCount: number
  state: PrecacheTrackState
  bytes: number
  error: string | null
}

export interface TrackCandidate {
  id: string
  title: string
  artist: string | null
  album: string | null
}

export interface TrackListLine {
  line: number
  text: string
  state: 'matched' | 'ambiguous' | 'unmatched'
  candidates: TrackCandidate[]
}

export const GIB = 1024 ** 3
export const MAX_LIST_BYTES = 2 * 1024 * 1024

export const qualityLabels: Record<string, string> = {
  high: '高 · 256 kbps',
  medium: '中 · 192 kbps',
  low: '低 · 128 kbps'
}

export const trackStateLabels: Record<PrecacheTrackState, string> = {
  pending: '等待转码',
  converting: '转码中',
  cached: '已缓存',
  'not-needed': '无需转码',
  missing: '音频缺失',
  'no-space': '容量不足',
  failed: '失败'
}

export const trackStateTypes: Record<PrecacheTrackState, 'success' | 'info' | 'warning' | 'danger' | 'primary'> = {
  pending: 'info',
  converting: 'primary',
  cached: 'success',
  'not-needed': 'info',
  missing: 'warning',
  'no-space': 'warning',
  failed: 'danger'
}

/** How the audio source of this deployment affects caching. */
export const storageModes: Record<StorageMode, { label: string; hint: string; listHint: string }> = {
  minio: {
    label: 'MinIO 对象存储',
    hint: '转码前会先把原文件从 MinIO 临时复制到缓存磁盘，完成后立即删除，因此磁盘需额外留出一首原文件的空间。MinIO 暂时不可用时会自动暂停，恢复后继续。',
    listHint: '文件名按上传时的原文件名匹配。'
  },
  local: {
    label: '本地文件夹存储',
    hint: '直接读取存储目录中的原文件，不产生临时副本。如果缓存与音乐位于同一磁盘，缓存容量会占用可存放音乐的空间。',
    listHint: '文件名按上传时的原文件名匹配。'
  },
  direct: {
    label: '直读音乐文件夹',
    hint: '直接读取只读音乐目录，缓存写在目录之外，不会改动您的音乐文件。外置硬盘断开时会自动暂停，重新连接后继续；文件被替换后会自动重新转码。',
    listHint: '支持音乐目录中的相对路径，也支持播放器导出的 M3U 播放列表。'
  }
}

export function formatBytes(bytes: number | null | undefined): string {
  if (bytes === null || bytes === undefined || !Number.isFinite(bytes)) return '—'
  if (bytes >= GIB) return `${(bytes / GIB).toFixed(bytes >= 100 * GIB ? 0 : 1)} GB`
  if (bytes >= 1024 ** 2) return `${Math.round(bytes / 1024 ** 2)} MB`
  return bytes > 0 ? `${Math.max(1, Math.round(bytes / 1024))} KB` : '0 MB'
}

export function precacheSummary(status: AudioCacheStatus): { text: string; tone: 'info' | 'warning' | 'success' } {
  const { counts, state, totalTracks } = status.precache
  if (totalTracks === 0) return { text: '还没有需要预缓存的歌曲。', tone: 'info' }
  const waiting = (counts.pending ?? 0) + (counts.converting ?? 0)
  switch (state) {
    case 'library-offline':
      return { text: '音乐目录当前不可访问，可能是硬盘未连接。预缓存已暂停，恢复后会自动继续。', tone: 'warning' }
    case 'storage-unavailable':
      return { text: 'MinIO 当前不可用。预缓存已暂停，恢复后会自动继续。', tone: 'warning' }
    case 'disk-full':
      return { text: '缓存磁盘剩余空间不足（需保留至少 1 GB）。预缓存已暂停，请清理磁盘或调小缓存容量。', tone: 'warning' }
    case 'checking':
      return { text: '正在检查歌曲…', tone: 'info' }
    case 'converting':
      return { text: `正在后台转码，还剩 ${waiting} 首。有人播放时会优先让出资源。`, tone: 'info' }
  }
  if (waiting > 0) return { text: `${waiting} 首等待处理。`, tone: 'info' }
  if (counts['no-space']) return { text: `${counts['no-space']} 首超出预缓存容量，未缓存。可增大缓存容量或减少歌曲。`, tone: 'warning' }
  if (counts.failed) return { text: `${counts.failed} 首转码失败，点击「重新检查」可立即重试。`, tone: 'warning' }
  return { text: '所有可缓存的歌曲均已就绪。', tone: 'success' }
}

/** Lists exported by Excel or older Windows players are often GBK or UTF-16 instead of UTF-8. */
export function decodeSongList(bytes: Uint8Array): string {
  if (bytes[0] === 0xff && bytes[1] === 0xfe) return new TextDecoder('utf-16le').decode(bytes)
  if (bytes[0] === 0xfe && bytes[1] === 0xff) return new TextDecoder('utf-16be').decode(bytes)
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(bytes)
  } catch {
    return new TextDecoder('gb18030').decode(bytes)
  }
}

/** Every track to add: all copies of clear matches, plus what was picked for the unclear ones. */
export function selectedTrackIds(lines: TrackListLine[], choices: Record<number, string | undefined>): string[] {
  const ids = lines.flatMap((line) => {
    if (line.state === 'matched') return line.candidates.map((candidate) => candidate.id)
    const choice = line.state === 'ambiguous' ? choices[line.line] : undefined
    return choice ? [choice] : []
  })
  return [...new Set(ids)]
}

export function describeCandidate(candidate: TrackCandidate): string {
  return [candidate.title, candidate.artist, candidate.album].filter(Boolean).join(' · ')
}
