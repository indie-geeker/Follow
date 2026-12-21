import assert from 'node:assert/strict'
import test from 'node:test'
import {
  formatDateTime,
  formatDuration,
  formatDurationMilliseconds
} from '../src/utils/formatters.ts'
import {
  buildTrackStreamUrl,
  createAudioPreviewRecovery
} from '../src/utils/audioPreview.ts'
import {
  filterReviewGroupsByStatus,
  hasActiveMusicImportBatch,
  isReviewGroupReadOnly
} from '../src/utils/musicImportReview.ts'

test('formatDuration formats seconds safely including zero and non-finite inputs', () => {
  assert.equal(formatDuration(0), '0:00')
  assert.equal(formatDuration(65), '1:05')
  assert.equal(formatDuration(185.9), '3:05')
  assert.equal(formatDuration(-10), '0:00')
  assert.equal(formatDuration(null), '0:00')
  assert.equal(formatDuration(undefined), '0:00')
  assert.equal(formatDuration(Number.NaN), '0:00')
})

test('formatDurationMilliseconds formats milliseconds or returns unknown placeholder', () => {
  assert.equal(formatDurationMilliseconds(180000), '3:00')
  assert.equal(formatDurationMilliseconds(125400), '2:05')
  assert.equal(formatDurationMilliseconds(null), '未知')
  assert.equal(formatDurationMilliseconds(undefined), '未知')
})

test('formatDateTime returns fallback for missing or invalid dates and formats valid timestamps', () => {
  assert.equal(formatDateTime(null), '—')
  assert.equal(formatDateTime(''), '—')
  assert.equal(formatDateTime('not-a-date'), '—')
  const formatted = formatDateTime('2026-06-15T08:30:00Z', 'full')
  assert.match(formatted, /2026/)
})

test('audio preview helper builds same-origin stream URL and refreshes session once on error', async () => {
  assert.equal(buildTrackStreamUrl('track-42'), '/api/tracks/track-42/stream')

  let refreshes = 0
  let fatalCalls = 0
  let playCalls = 0
  let loadCalls = 0
  const audio = {
    src: '/api/tracks/track-42/stream',
    load() { loadCalls += 1 },
    play() { playCalls += 1 },
    pause() {},
    removeAttribute() { this.src = '' }
  }

  const recovery = createAudioPreviewRecovery({
    refreshSession: async () => { refreshes += 1 },
    onFatalError: () => { fatalCalls += 1 }
  })

  const first = await recovery.handleError(audio.src, audio)
  assert.equal(first, 'recovered')
  assert.equal(refreshes, 1)
  assert.equal(playCalls, 1)
  assert.equal(loadCalls, 2)
  assert.equal(fatalCalls, 0)

  const second = await recovery.handleError(audio.src, audio)
  assert.equal(second, 'failed')
  assert.equal(refreshes, 1)
  assert.equal(fatalCalls, 1)
})

test('review workflow helpers classify active batches, read-only groups, and status filters', () => {
  assert.equal(hasActiveMusicImportBatch([{ status: 'completed' }, { status: 'awaitingReview' }]), false)
  assert.equal(hasActiveMusicImportBatch([{ status: 'completed' }, { status: 'analyzing' }]), true)
  assert.equal(hasActiveMusicImportBatch([{ status: 'queued' }]), true)
  assert.equal(hasActiveMusicImportBatch([{ status: 'applying' }]), true)

  assert.equal(isReviewGroupReadOnly('locked'), true)
  assert.equal(isReviewGroupReadOnly('applied'), true)
  assert.equal(isReviewGroupReadOnly('open'), false)
  assert.equal(isReviewGroupReadOnly('confirmed'), false)

  const sample = [
    { id: '1', status: 'open' },
    { id: '2', status: 'deferred' },
    { id: '3', status: 'confirmed' },
    { id: '4', status: 'locked' },
    { id: '5', status: 'applied' },
    { id: '6', status: 'conflict' }
  ] as Parameters<typeof filterReviewGroupsByStatus>[0]

  assert.deepEqual(filterReviewGroupsByStatus(sample, 'all').map(g => g.id), ['1', '2', '3', '4', '5', '6'])
  assert.deepEqual(filterReviewGroupsByStatus(sample, 'open').map(g => g.id), ['1', '6'])
  assert.deepEqual(filterReviewGroupsByStatus(sample, 'deferred').map(g => g.id), ['2'])
  assert.deepEqual(filterReviewGroupsByStatus(sample, 'decided').map(g => g.id), ['3', '4'])
  assert.deepEqual(filterReviewGroupsByStatus(sample, 'applied').map(g => g.id), ['5'])
})
