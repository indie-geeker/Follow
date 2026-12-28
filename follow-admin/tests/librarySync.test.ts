import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import { describePurgeResult, skippedMusicCount, sourceStateOf } from '../src/utils/librarySync.ts'

function readSource(relativePath: string): string {
  return readFileSync(fileURLToPath(new URL(`../src/${relativePath}`, import.meta.url)), 'utf8')
}

test('an empty library folder is distinguished from an unreadable one', () => {
  assert.equal(sourceStateOf({ sourceAvailable: true, sourceState: 'available' }), 'available')
  assert.equal(sourceStateOf({ sourceAvailable: false, sourceState: 'empty' }), 'empty')
  assert.equal(sourceStateOf({ sourceAvailable: false, sourceState: 'unavailable' }), 'unavailable')
  assert.equal(sourceStateOf({ sourceAvailable: true }), 'available')
  assert.equal(sourceStateOf(undefined), 'unavailable')
})

test('purge feedback explains tracks that were kept', () => {
  assert.equal(describePurgeResult({ deletedCount: 0 }), '当前没有缺失曲目需要清理')
  assert.equal(describePurgeResult({ deletedCount: 3, keptCount: 0 }), '已清理 3 首缺失曲目索引')
  assert.match(describePurgeResult({ deletedCount: 3, keptCount: 2 }), /已清理 3 首.*另有 2 首.*保留/)
  assert.match(describePurgeResult({ deletedCount: 0, keptCount: 2 }), /没有清理任何曲目.*2 首/)
})

test('only skipped music counts as needing attention', () => {
  const group = (count: number, needsAttention: boolean) => ({ reason: 'r', count, needsAttention, samples: [] })
  assert.equal(skippedMusicCount([group(2, true), group(9, false), group(1, true)]), 3)
  assert.equal(skippedMusicCount(null), 0)
})

test('destructive library actions state their scope before confirmation', () => {
  const sync = readSource('views/music/LibrarySyncView.vue')
  const tracks = readSource('views/music/TracksView.vue')
  assert.match(sync, /pendingMissingTracks/)
  assert.match(sync, /pendingMissingPaths\?\.slice/)
  assert.match(tracks, /不受当前搜索和筛选影响/)
  assert.match(tracks, /播放记录也会一并删除且无法恢复/)
})

test('links into the track list apply their filters to the first request', () => {
  const tracks = readSource('views/music/TracksView.vue')
  assert.match(tracks, /applyRouteQueryFilters\(\)\n(?:\s*\/\/.*\n)?\s*void trackBrowser\.search\(\)/)
})

test('the followed sync run is compared with the address instead of skipping one change', () => {
  const sync = readSource('views/music/LibrarySyncView.vue')
  assert.doesNotMatch(sync, /skipNextQueryWatch/)
  assert.match(sync, /nextId === trackedRun\.value\?\.id\) return/)
})
