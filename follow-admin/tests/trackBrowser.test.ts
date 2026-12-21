import test from 'node:test'
import assert from 'node:assert/strict'
import { createTrackBrowser } from '../src/utils/trackBrowser.ts'

function deferred<T>() {
  let resolve!: (value: T) => void
  let reject!: (error: Error) => void
  const promise = new Promise<T>((ok, no) => {
    resolve = ok
    reject = no
  })
  return { promise, resolve, reject }
}
const result = (id: string) => ({ tracks: [{ id, title: id }], totalCount: 1 })

test('query changes reset pagination and send full-library filters', async () => {
  const requests: unknown[] = []
  const browser = createTrackBrowser(async (params) => {
    requests.push(params)
    return result('song')
  })
  await browser.load(4)
  browser.filters.search = '  夜航  '
  browser.filters.artistId = 'artist-1'
  browser.filters.albumId = 'album-2'
  await browser.search()
  assert.deepEqual(requests[1], {
    page: 1,
    pageSize: 20,
    search: '夜航',
    artistId: 'artist-1',
    albumId: 'album-2'
  })
  assert.equal(browser.state.page, 1)
})

test('older result cannot overwrite newer search or pagination', async () => {
  const old = deferred<ReturnType<typeof result>>()
  const next = deferred<ReturnType<typeof result>>()
  let calls = 0
  const browser = createTrackBrowser(() => (++calls === 1 ? old.promise : next.promise))
  const first = browser.load(1)
  const second = browser.load(2)
  next.resolve(result('new'))
  await second
  old.resolve(result('old'))
  await first
  assert.equal(browser.state.tracks[0]?.id, 'new')
  assert.equal(browser.state.page, 2)
})

test('stale failures do not interrupt latest loading or publish errors', async () => {
  const old = deferred<ReturnType<typeof result>>()
  const next = deferred<ReturnType<typeof result>>()
  let calls = 0
  const browser = createTrackBrowser(() => (++calls === 1 ? old.promise : next.promise))
  const first = browser.load(1)
  const second = browser.load(2)
  old.reject(new Error('old failure'))
  await first
  assert.equal(browser.state.loading, true)
  assert.equal(browser.state.error, '')
  next.resolve(result('new'))
  await second
  assert.equal(browser.state.loading, false)
})

test('reset clears every filter and failed loads can be retried', async () => {
  let fail = true
  const browser = createTrackBrowser(async () => {
    if (fail) throw new Error('offline')
    return result('recovered')
  })
  browser.filters.search = 'a'
  browser.filters.artistId = 'b'
  await browser.search()
  assert.ok(browser.state.error)
  fail = false
  await browser.reset()
  assert.deepEqual({ ...browser.filters }, { search: '', artistId: '', albumId: '', includeMissing: false, onlyMissing: false })
  assert.equal(browser.state.error, '')
  assert.equal(browser.state.tracks[0]?.id, 'recovered')
})

test('onlyMissing filter takes precedence over includeMissing in query params', async () => {
  const requests: unknown[] = []
  const browser = createTrackBrowser(async (params) => {
    requests.push(params)
    return result('missing-song')
  })
  browser.filters.onlyMissing = true
  await browser.search()
  assert.deepEqual(requests[0], {
    page: 1,
    pageSize: 20,
    search: undefined,
    artistId: undefined,
    albumId: undefined,
    onlyMissing: true
  })
})
