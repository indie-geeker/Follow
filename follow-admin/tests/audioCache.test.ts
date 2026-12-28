import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import {
  decodeSongList, formatBytes, GIB, precacheSummary, selectedTrackIds, type AudioCacheStatus, type TrackListLine
} from '../src/utils/audioCache.ts'

function status(state: string, counts: AudioCacheStatus['precache']['counts'], totalTracks = 5): AudioCacheStatus {
  return { precache: { state, counts, totalTracks } } as AudioCacheStatus
}

test('song lists are readable in the encodings players and Excel write', () => {
  assert.equal(decodeSongList(new TextEncoder().encode('晴天')), '晴天')
  assert.equal(decodeSongList(Uint8Array.from([0xc7, 0xe7, 0xcc, 0xec])), '晴天')
  assert.equal(decodeSongList(Uint8Array.from([0xff, 0xfe, 0x74, 0x66, 0x29, 0x59])), '晴天')
})

test('sizes stay short at every scale', () => {
  assert.equal(formatBytes(4 * GIB), '4.0 GB')
  assert.equal(formatBytes(368 * GIB), '368 GB')
  assert.equal(formatBytes(5 * 1024 ** 2), '5 MB')
  assert.equal(formatBytes(10), '1 KB')
  assert.equal(formatBytes(0), '0 MB')
  assert.equal(formatBytes(null), '—')
})

test('the summary names the outage of each storage mode', () => {
  assert.match(precacheSummary(status('library-offline', { pending: 5 })).text, /硬盘/)
  assert.match(precacheSummary(status('storage-unavailable', { pending: 5 })).text, /MinIO/)
  assert.match(precacheSummary(status('disk-full', { pending: 5 })).text, /磁盘/)
  assert.match(precacheSummary(status('converting', { pending: 2, converting: 1, cached: 2 })).text, /3 首/)
  assert.equal(precacheSummary(status('idle', { cached: 5 })).tone, 'success')
  assert.equal(precacheSummary(status('idle', { cached: 4, 'no-space': 1 })).tone, 'warning')
  assert.equal(precacheSummary(status('idle', {}, 0)).tone, 'info')
})

test('only clear matches and explicit choices are added, each once', () => {
  const candidate = (id: string) => ({ id, title: id, artist: null, album: null })
  const lines: TrackListLine[] = [
    { line: 1, text: 'a', state: 'matched', candidates: [candidate('a1'), candidate('a2')] },
    { line: 2, text: 'b', state: 'ambiguous', candidates: [candidate('b1'), candidate('b2')] },
    { line: 3, text: 'c', state: 'ambiguous', candidates: [candidate('c1'), candidate('c2')] },
    { line: 4, text: 'd', state: 'unmatched', candidates: [] },
    { line: 5, text: 'a', state: 'matched', candidates: [candidate('a1')] }
  ]
  assert.deepEqual(selectedTrackIds(lines, { 2: 'b2' }), ['a1', 'a2', 'b2'])
})

test('an emptied custom capacity is reported instead of saving the default', () => {
  const view = readFileSync(new URL('../src/views/music/AudioCacheView.vue', import.meta.url), 'utf8')
  assert.match(view, /capacityMissing = computed\(\(\) => !form\.useDefault && form\.gigabytes == null\)/)
  assert.match(view, /capacityMissing\.value \|\| saving\.value\) return/)
  assert.match(view, /:disabled="!dirty \|\| capacityMissing/)
})
