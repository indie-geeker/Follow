export type LibrarySourceState = 'available' | 'empty' | 'unavailable'

export interface IgnoredGroup {
  reason: string
  count: number
  needsAttention: boolean
  samples: string[]
}

export interface PurgeResult {
  deletedCount: number
  keptCount?: number
}

export function sourceStateOf(
  status: { sourceAvailable: boolean; sourceState?: string } | undefined
): LibrarySourceState {
  if (status?.sourceState === 'empty') return 'empty'
  return status?.sourceAvailable ? 'available' : 'unavailable'
}

export const sourceStateLabels: Record<LibrarySourceState, string> = {
  available: '目录可读',
  empty: '目录为空，硬盘可能未连接',
  unavailable: '目录不可读'
}

/** Skipped music is worth a look; covers, lyrics and hidden files are expected. */
export function skippedMusicCount(groups: IgnoredGroup[] | null | undefined): number {
  return (groups ?? []).reduce((sum, group) => sum + (group.needsAttention ? group.count : 0), 0)
}

export function describePurgeResult({ deletedCount, keptCount = 0 }: PurgeResult): string {
  const kept = keptCount > 0
    ? `另有 ${keptCount} 首因文件仍在或无法确认而保留，请先执行增量同步`
    : ''
  if (deletedCount > 0) return [`已清理 ${deletedCount} 首缺失曲目索引`, kept].filter(Boolean).join('；')
  return kept ? `没有清理任何曲目；${kept}` : '当前没有缺失曲目需要清理'
}
