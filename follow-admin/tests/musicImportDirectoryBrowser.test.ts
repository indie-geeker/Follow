import assert from 'node:assert/strict'
import test from 'node:test'
import { createMusicImportDirectoryBrowser } from '../src/utils/musicImportDirectoryBrowser.ts'
import type { MusicImportDirectoryPage } from '../src/types/musicImport.ts'

function page(relativeDirectory: string, pageNumber = 1): MusicImportDirectoryPage {
  return { relativeDirectory, parentRelativeDirectory: relativeDirectory ? '' : null,
    directories: [], totalCount: 0, page: pageNumber, pageSize: 20, totalPages: 0 }
}
function deferred() {
  let resolve!: (value: MusicImportDirectoryPage) => void
  let reject!: (error: unknown) => void
  const promise = new Promise<MusicImportDirectoryPage>((ok, no) => { resolve = ok; reject = no })
  return { promise, resolve, reject }
}

test('navigation selects the confirmed directory and resets pagination', async () => {
  const requests: unknown[] = []
  const browser = createMusicImportDirectoryBrowser(async (params) => {
    requests.push(params)
    return page(params.relativeDirectory, params.page)
  })
  await browser.load('', 3)
  await browser.load('无损/古典')
  assert.equal(browser.state.result?.relativeDirectory, '无损/古典')
  assert.deepEqual(requests[1], { relativeDirectory: '无损/古典', page: 1, pageSize: 20 })
})

test('out-of-order replies cannot replace the current directory', async () => {
  const first = deferred()
  const second = deferred()
  let calls = 0
  const browser = createMusicImportDirectoryBrowser(() => ++calls === 1 ? first.promise : second.promise)
  const oldRequest = browser.load('old')
  const latestRequest = browser.load('new')
  second.resolve(page('new'))
  await latestRequest
  first.resolve(page('old'))
  await oldRequest
  assert.equal(browser.state.result?.relativeDirectory, 'new')
  assert.equal(browser.state.loading, false)
})

test('failed navigation preserves selection, displays the error and retries the failed target', async () => {
  let fail = false
  const browser = createMusicImportDirectoryBrowser(async (params) => {
    if (fail) throw { response: { data: { message: '目录已移除' } } }
    return page(params.relativeDirectory, params.page)
  })
  await browser.load('safe')
  fail = true
  await browser.load('missing', 2)
  assert.equal(browser.state.result?.relativeDirectory, 'safe')
  assert.equal(browser.state.error, '目录已移除')
  fail = false
  await browser.retry()
  assert.equal(browser.state.result?.relativeDirectory, 'missing')
  assert.equal(browser.state.result?.page, 2)
  assert.equal(browser.state.error, '')
})

test('stale failures and responses after disposal cannot change selection or current loading', async () => {
  const old = deferred()
  const latest = deferred()
  let calls = 0
  const browser = createMusicImportDirectoryBrowser(() => ++calls === 1 ? old.promise : latest.promise)
  const firstRequest = browser.load('old')
  const nextRequest = browser.load('latest')
  old.reject(new Error('old error'))
  await firstRequest
  assert.equal(browser.state.error, '')
  assert.equal(browser.state.loading, true)
  browser.dispose()
  latest.resolve(page('latest'))
  await nextRequest
  assert.equal(browser.state.result, null)
})
