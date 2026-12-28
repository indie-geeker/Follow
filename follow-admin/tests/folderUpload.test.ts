import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { createFolderUploader, selectMusicFolder } from '../src/utils/folderUpload.ts'
import type { FolderUploadApi } from '../src/api/musicImportFolderUploadClient.ts'
import type { FolderUpload, FolderUploadFile, UploadFileManifest } from '../src/types/musicImportFolderUpload.ts'

function file(path: string, bytes: number[], lastModified = 1) {
  const result = new File([new Uint8Array(bytes)], path.split('/').at(-1)!, { lastModified })
  Object.defineProperty(result, 'webkitRelativePath', { value: path })
  return result
}
function fakeApi() {
  const upload: FolderUpload = { id: 'upload', batchId: 'upload', folderName: '音乐', expectedFileCount: 0,
    totalBytes: 0, registeredFileCount: 0, completedFileCount: 0, uploadedBytes: 0, chunkSize: 4,
    concurrency: 3, manifestSealed: false, status: 'uploading', expiresAt: '2026-10-15T00:00:00Z' }
  const files = new Map<string, FolderUploadFile>()
  const sent: { id: string; part: number; bytes: number }[] = []
  let completeCalls = 0
  let afterPart: (() => void) | null = null
  let active = 0; let maximumActive = 0
  const snapshot = () => structuredClone(upload)
  const api: FolderUploadApi = {
    async create(request) { upload.folderName = request.folderName; upload.expectedFileCount = request.fileCount; upload.totalBytes = request.totalBytes; return snapshot() },
    async get() { return snapshot() },
    async register(_id, manifest: UploadFileManifest[]) {
      for (const entry of manifest) if (!files.has(entry.relativePath)) files.set(entry.relativePath, { ...entry, id: String(files.size), completed: false, parts: [] })
      upload.registeredFileCount = files.size
      return snapshot()
    },
    async seal() { upload.manifestSealed = true; return snapshot() },
    async files(_id, page) { return { files: [...files.values()].slice((page - 1) * 100, page * 100).map(value => structuredClone(value)), page, pageSize: 100, totalCount: files.size } },
    async file(_id, id) { return structuredClone([...files.values()].find(file => file.id === id)!) },
    async part(_id, id, partNumber, blob, sha256, signal) {
      active++; maximumActive = Math.max(maximumActive, active)
      try {
        await new Promise(resolve => setTimeout(resolve, 2))
        if (signal?.aborted) throw new DOMException('Paused', 'AbortError')
        const target = [...files.values()].find(file => file.id === id)!
        const part = { partNumber, length: blob.size, sha256 }
        target.parts.push(part); upload.uploadedBytes += blob.size; sent.push({ id, part: partNumber, bytes: blob.size })
        afterPart?.()
        return part
      } finally { active-- }
    },
    async completeFile(_id, id) { const target = [...files.values()].find(file => file.id === id)!; target.completed = true; upload.completedFileCount++; return structuredClone(target) },
    async complete() { completeCalls++; upload.status = 'completed'; return snapshot() },
    async cancel() { upload.status = 'cancelled'; return snapshot() }
  }
  return { api, upload, files, sent, setAfterPart(value: (() => void) | null) { afterPart = value },
    get maximumActive() { return maximumActive }, get completeCalls() { return completeCalls } }
}

test('folder selection preserves nested same-name files and ignores unsupported files', () => {
  const result = selectMusicFolder([file('音乐/A/song.mp3', [1]), file('音乐/B/song.mp3', [2]), file('音乐/notes.txt', [3])], 1024)
  assert.equal(result.folderName, '音乐'); assert.equal(result.totalBytes, 2); assert.equal(result.ignored, 1)
  assert.deepEqual(result.files.map(entry => entry.relativePath), ['音乐/A/song.mp3', '音乐/B/song.mp3'])
  assert.throws(() => selectMusicFolder([file('音乐/../song.mp3', [1])], 1024), /路径无效/)
  assert.throws(() => selectMusicFolder([file('音乐/song.mp3', [])], 1024), /文件大小/)
})

test('folder queue completes one batch with bounded concurrency and small slices', async () => {
  const remote = fakeApi(); const uploader = createFolderUploader(remote.api)
  uploader.choose(Array.from({ length: 8 }, (_, index) => file(`音乐/${index}.mp3`, [index])), 1024)
  await uploader.run('idempotency')
  assert.equal(uploader.state.error, ''); assert.equal(uploader.state.upload?.status, 'completed')
  assert.equal(remote.completeCalls, 1); assert.equal(uploader.state.completedFiles, 8)
  assert.ok(remote.maximumActive <= 3 && remote.maximumActive > 1)
  assert.equal(remote.sent.reduce((sum, part) => sum + part.bytes, 0), 8)
})

test('a fresh page resumes durable parts without retransmitting the first part', async () => {
  const remote = fakeApi(); const original = file('音乐/song.mp3', [1, 2, 3, 4, 5, 6, 7])
  const firstPage = createFolderUploader(remote.api)
  firstPage.choose([original], 1024); remote.setAfterPart(() => firstPage.pause())
  await firstPage.run('first-page')
  assert.equal(remote.completeCalls, 0); assert.equal(remote.upload.uploadedBytes, 4)
  assert.equal(firstPage.state.running, false)
  remote.setAfterPart(null)
  const resumed = createFolderUploader(remote.api)
  await resumed.load('upload'); resumed.choose([original], 1024); await resumed.run('new-page')
  assert.equal(resumed.state.upload?.status, 'completed')
  assert.deepEqual(remote.sent.map(part => part.part), [0, 1])
  assert.equal(resumed.state.uploadedBytes, 7)
})

test('resume rejects changed content even when file size and timestamp match', async () => {
  const remote = fakeApi(); const firstPage = createFolderUploader(remote.api)
  firstPage.choose([file('音乐/song.mp3', [1, 2, 3, 4, 5])], 1024)
  remote.setAfterPart(() => firstPage.pause()); await firstPage.run('original')
  remote.setAfterPart(null)
  const resumed = createFolderUploader(remote.api)
  await resumed.load('upload'); resumed.choose([file('音乐/song.mp3', [9, 9, 9, 9, 5])], 1024)
  await resumed.run('changed')
  assert.match(resumed.state.error, /内容已发生变化/)
  assert.equal(remote.sent.length, 1); assert.equal(remote.completeCalls, 0)
})

test('one file failure stops the queue and leaves the task resumable', async () => {
  const remote = fakeApi(); remote.api.part = async () => { throw { response: { status: 400, data: { message: '分片校验失败' } } } }
  const uploader = createFolderUploader(remote.api)
  uploader.choose([file('音乐/song.mp3', [1]), file('音乐/other.mp3', [2])], 1024)
  await uploader.run('failure')
  assert.match(uploader.state.error, /分片校验失败/); assert.equal(uploader.state.running, false)
  assert.equal(remote.completeCalls, 0); assert.equal(uploader.state.upload?.status, 'uploading')
})

test('folder selection supports opus/aiff and ignores macOS metadata and hidden files', () => {
  const result = selectMusicFolder([
    file('音乐/track.opus', [1, 2]),
    file('音乐/master.aiff', [3, 4]),
    file('音乐/._track.opus', [9, 9]),
    file('音乐/__MACOSX/track.mp3', [8, 8]),
    file('音乐/.DS_Store', [7])
  ], 1024)
  assert.deepEqual(result.files.map(entry => entry.relativePath), ['音乐/track.opus', '音乐/master.aiff'])
  assert.equal(result.ignored, 3)
})

test('resume skips already-completed files without fetching part history again', async () => {
  const remote = fakeApi()
  let fileInspectCalls = 0
  const originalFile = remote.api.file
  remote.api.file = async (...args) => {
    fileInspectCalls++
    return originalFile(...args)
  }
  const doneFile = file('音乐/done.mp3', [1, 2])
  const pendingFile = file('音乐/pending.mp3', [3, 4, 5, 6, 7])
  const firstPage = createFolderUploader(remote.api)
  firstPage.choose([doneFile, pendingFile], 1024)
  let paused = false
  remote.setAfterPart(() => {
    if (!paused && remote.upload.completedFileCount >= 1) {
      paused = true
      firstPage.pause()
    }
  })
  await firstPage.run('resume-skip')
  remote.setAfterPart(null)
  assert.equal(remote.upload.completedFileCount, 1)

  fileInspectCalls = 0
  const resumed = createFolderUploader(remote.api)
  await resumed.load('upload')
  resumed.choose([doneFile, pendingFile], 1024)
  await resumed.run('resume-skip-2')
  assert.equal(resumed.state.upload?.status, 'completed')
  assert.equal(fileInspectCalls, 1)
})

test('only a 404 counts as a missing upload; other load errors can be retried', async () => {
  const remote = fakeApi()
  const originalGet = remote.api.get
  const failWith = (status?: number) => {
    remote.api.get = async () => {
      throw Object.assign(new Error('failed'), { isAxiosError: true, response: status ? { status } : undefined })
    }
  }
  const page = createFolderUploader(remote.api)

  for (const status of [undefined, 503]) {
    failWith(status)
    await page.load('upload')
    assert.equal(page.state.missing, false)
    assert.notEqual(page.state.error, '')
    assert.equal(page.state.loading, false)
  }

  failWith(404)
  await page.load('upload')
  assert.equal(page.state.missing, true)

  remote.api.get = originalGet
  await page.load('upload')
  assert.equal(page.state.missing, false)
  assert.equal(page.state.error, '')
  assert.equal(page.state.upload?.id, 'upload')
})

test('the folder page forgets its draft only when the upload is finished or missing', () => {
  const view = readFileSync(new URL('../src/views/music/imports/MusicImportFolderUploadView.vue', import.meta.url), 'utf8')
  assert.match(view, /if \(terminal\.value \|\| state\.missing\) saveDraft\(null\)/)
  assert.match(view, /v-if="loadFailed"[^>]*@click="loadUpload\(/)
})
