import { reactive } from 'vue'
import { isAxiosError } from 'axios'
import type { FolderUploadApi } from '../api/musicImportFolderUploadClient.ts'
import type { FolderUpload, FolderUploadFile, UploadFileManifest } from '../types/musicImportFolderUpload.ts'
import { getApiErrorMessage } from './apiError.ts'

export interface SelectedMusicFile extends UploadFileManifest { file: File; sidecar?: File }
const allowed = /\.(mp3|flac|wav|aac|ogg|m4a|opus|aiff|aif)$/i
const ignoredSegments = new Set(['__macosx', '@eadir', '.trashes', '.spotlight-v100', '.fseventsd', '.temporaryitems'])

function isIgnoredRelativePath(relativePath: string): boolean {
  return relativePath.split('/').some(segment => {
    const lower = segment.toLowerCase()
    return segment.startsWith('._') ||
      (segment.startsWith('.') && segment !== '.' && segment !== '..') ||
      ignoredSegments.has(lower)
  })
}

export function selectMusicFolder(files: File[], maximumFileBytes: number) {
  const sidecars = new Map<string, File | null>()
  for (const file of files) {
    const relativePath = file.webkitRelativePath || file.name
    if (isIgnoredRelativePath(relativePath)) continue
    if (!/\.lrc$/i.test(file.name) || file.size < 1 || file.size > 1024 * 1024) continue
    const key = relativePath.slice(0, -4).toLowerCase()
    sidecars.set(key, sidecars.has(key) ? null : file)
  }
  const selected: SelectedMusicFile[] = []
  const seen = new Set<string>()
  let totalBytes = 0
  for (const file of files) {
    const relativePath = file.webkitRelativePath || file.name
    if (isIgnoredRelativePath(relativePath)) continue
    if (!allowed.test(file.name)) continue
    if (relativePath.length > 1024 || relativePath.split('/').some(part => !part || part === '.' || part === '..') || /[\\\p{Cc}]/u.test(relativePath)) {
      throw new Error(`文件路径无效：${file.name}`)
    }
    if (file.size < 1 || file.size > maximumFileBytes) throw new Error(`文件大小超出限制：${relativePath}`)
    if (seen.has(relativePath)) throw new Error(`文件路径重复：${relativePath}`)
    seen.add(relativePath)
    totalBytes += file.size
    const sidecar = sidecars.get(relativePath.slice(0, relativePath.lastIndexOf('.')).toLowerCase())
    selected.push({ file, relativePath, length: file.size, lastModifiedMilliseconds: file.lastModified, ...(sidecar ? { sidecar } : {}) })
  }
  if (!selected.length) throw new Error('所选文件夹没有支持的音乐文件。')
  if (selected.length > 100_000 || totalBytes > 100 * 1024 ** 3) throw new Error('每批最多 100000 个文件、100GB，请分批上传。')
  const folderName = selected[0]!.relativePath.includes('/') ? selected[0]!.relativePath.split('/')[0]! : '选择的音乐文件'
  if (folderName.length > 128) throw new Error('文件夹名称不能超过 128 个字符。')
  return { files: selected, folderName, totalBytes, ignored: files.length - selected.length }
}

function aborted(signal: AbortSignal) {
  if (signal.aborted) throw new DOMException('上传已暂停', 'AbortError')
}
export async function chunkSha256(blob: Blob): Promise<string> {
  if (!crypto.subtle) throw new Error('当前地址无法校验文件，请通过 HTTPS 或 localhost 打开网页后上传。')
  const digest = await crypto.subtle.digest('SHA-256', await blob.arrayBuffer())
  return [...new Uint8Array(digest)].map(value => value.toString(16).padStart(2, '0')).join('')
}
async function delay(milliseconds: number, signal: AbortSignal) {
  aborted(signal)
  await new Promise<void>((resolve, reject) => {
    const abort = () => { clearTimeout(timer); reject(new DOMException('上传已暂停', 'AbortError')) }
    const timer = setTimeout(() => { signal.removeEventListener('abort', abort); resolve() }, milliseconds)
    signal.addEventListener('abort', abort, { once: true })
  })
}
export async function retryUpload<T>(action: () => Promise<T>, signal: AbortSignal): Promise<T> {
  for (let attempt = 0; ; attempt++) {
    aborted(signal)
    try { return await action() } catch (error) {
      aborted(signal)
      const response = (error as { response?: { status?: number; headers?: Record<string, string>; data?: { message?: string } } }).response
      const status = response?.status
      const retryable = !status || status === 408 || status === 429 || status >= 500 ||
        (status === 409 && response?.data?.message?.includes('状态已变化'))
      if (!retryable || attempt >= 5) throw error
      const retryAfter = Number(response?.headers?.['retry-after'])
      await delay(Number.isFinite(retryAfter) && retryAfter > 0 ? retryAfter * 1000 : Math.min(30_000, 1000 * 2 ** attempt), signal)
    }
  }
}

export function createFolderUploader(api: FolderUploadApi, onCreated?: (upload: FolderUpload) => Promise<void> | void) {
  const state = reactive({
    upload: null as FolderUpload | null, selectedCount: 0, selectedBytes: 0, ignoredCount: 0, folderName: '',
    running: false, loading: false, missing: false, paused: false, error: '', phase: '', uploadedBytes: 0, completedFiles: 0,
    activeFiles: {} as Record<string, string>, activeBytes: {} as Record<string, number>
  })
  let selection: SelectedMusicFile[] = []
  let controller: AbortController | null = null
  let disposed = false
  let loadVersion = 0

  function choose(files: File[], maximumFileBytes: number) {
    if (state.running) throw new Error('请先暂停上传。')
    const result = selectMusicFolder(files, maximumFileBytes)
    if (state.upload && (result.folderName !== state.upload.folderName || result.files.length !== state.upload.expectedFileCount || result.totalBytes !== state.upload.totalBytes)) {
      throw new Error('所选文件夹与原任务不一致，请重新选择原文件夹。')
    }
    selection = result.files
    state.selectedCount = selection.length; state.selectedBytes = result.totalBytes
    state.folderName = result.folderName; state.ignoredCount = result.ignored; state.error = ''; state.paused = false
  }

  async function load(id: string) {
    const version = ++loadVersion
    state.loading = true; state.error = ''; state.missing = false
    try {
      const upload = await api.get(id)
      if (disposed || version !== loadVersion) return
      state.upload = upload; state.folderName = upload.folderName
      state.uploadedBytes = upload.uploadedBytes; state.completedFiles = upload.completedFileCount
    } catch (error) {
      if (disposed || version !== loadVersion) return
      state.missing = isAxiosError(error) && error.response?.status === 404
      state.error = getApiErrorMessage(error, '无法读取上传任务')
    }
    finally { if (!disposed && version === loadVersion) state.loading = false }
  }

  function pause() { state.paused = true; controller?.abort() }
  function reset() {
    if (state.running) throw new Error('请先暂停上传。')
    loadVersion++; selection = []
    state.upload = null; state.selectedCount = 0; state.selectedBytes = 0; state.ignoredCount = 0
    state.folderName = ''; state.error = ''; state.phase = ''; state.uploadedBytes = 0; state.completedFiles = 0; state.paused = false; state.missing = false
  }

  async function run(clientRequestId: string) {
    if (state.running || disposed || !selection.length) return
    controller = new AbortController()
    const signal = controller.signal
    state.running = true; state.paused = false; state.error = ''
    const request = <T>(action: () => Promise<T>) => retryUpload(action, signal)
    try {
      state.phase = '正在登记文件清单'
      let upload = state.upload
      if (!upload) {
        upload = await request(() => api.create({ clientRequestId, folderName: state.folderName, fileCount: selection.length, totalBytes: state.selectedBytes }, signal))
        aborted(signal); state.upload = upload
        await onCreated?.(upload)
      }
      const id = upload.id
      if (upload.status !== 'uploading') throw new Error('此任务已经完成、暂停、取消或过期。')
      for (let offset = 0; offset < selection.length; offset += 200) {
        const manifest = selection.slice(offset, offset + 200).map(({ file: _, sidecar: _sidecar, ...entry }) => entry)
        await request(() => api.register(id, manifest, signal))
      }
      state.upload = await request(() => api.seal(id, signal))
      const byPath = new Map(selection.map(file => [file.relativePath, file]))
      const remoteFiles: FolderUploadFile[] = []
      for (let page = 1; ; page++) {
        const result = await request(() => api.files(id, page, signal))
        remoteFiles.push(...result.files)
        if (remoteFiles.length >= result.totalCount) break
        if (!result.files.length) throw new Error('服务器文件清单不完整。')
      }
      if (remoteFiles.length !== selection.length) throw new Error('服务器文件清单与所选文件夹不一致。')
      for (const remote of remoteFiles) {
        const local = byPath.get(remote.relativePath)
        if (!local || local.length !== remote.length || local.lastModifiedMilliseconds !== remote.lastModifiedMilliseconds) {
          throw new Error(`文件已发生变化：${remote.relativePath}，请创建新任务。`)
        }
      }
      const current = await request(() => api.get(id, signal))
      state.uploadedBytes = current.uploadedBytes; state.completedFiles = current.completedFileCount
      state.phase = '正在上传和校验音乐文件'
      let next = 0
      const uploadFile = async () => {
        while (next < remoteFiles.length) {
          aborted(signal)
          const remote = remoteFiles[next++]!
          if (remote.completed) continue
          const local = byPath.get(remote.relativePath)!
          const progress = await request(() => api.file(id, remote.id, signal))
          if (progress.completed) continue
          const parts = new Map(progress.parts.map(part => [part.partNumber, part]))
          state.activeFiles[remote.id] = remote.relativePath
          try {
            for (let partNumber = 0, offset = 0; offset < local.length; partNumber++, offset += current.chunkSize) {
              aborted(signal)
              const blob = local.file.slice(offset, Math.min(local.length, offset + current.chunkSize))
              const hash = await chunkSha256(blob)
              aborted(signal)
              const old = parts.get(partNumber)
              if (old) {
                if (old.sha256 !== hash || old.length !== blob.size) throw new Error(`文件内容已发生变化：${remote.relativePath}`)
                continue
              }
              if (progress.completed) throw new Error(`已完成文件的分片记录不完整：${remote.relativePath}`)
              await request(() => api.part(id, remote.id, partNumber, blob, hash, signal, loaded => {
                if (!signal.aborted) state.activeBytes[remote.id] = Math.min(blob.size, loaded)
              }))
              aborted(signal)
              state.activeBytes[remote.id] = 0
              state.uploadedBytes = Math.min(state.selectedBytes, state.uploadedBytes + blob.size)
            }
            if (!progress.completed) {
              await request(() => api.completeFile(id, remote.id, signal, local.sidecar))
              aborted(signal); state.completedFiles++
            }
          } finally { delete state.activeFiles[remote.id]; delete state.activeBytes[remote.id] }
        }
      }
      const results = await Promise.allSettled(Array.from({ length: Math.min(3, current.concurrency, remoteFiles.length) }, async () => {
        try { await uploadFile() } catch (error) {
          if (!signal.aborted) { state.error = getApiErrorMessage(error, '上传失败，请重新选择原文件夹后续传'); controller?.abort() }
          throw error
        }
      }))
      const failed = results.find(result => result.status === 'rejected')
      if (failed) throw failed.reason
      state.phase = '正在确认批次'
      state.upload = await request(() => api.complete(id, signal))
      state.uploadedBytes = state.upload.uploadedBytes; state.completedFiles = state.upload.completedFileCount
      state.phase = '上传完成，服务器正在分析'
    } catch (error) {
      if (!signal.aborted && !disposed) state.error = getApiErrorMessage(error, '上传失败，请重试')
      if (!disposed && state.upload?.status !== 'cancelled') state.phase = state.error ? '上传中断，可继续上传' : '上传已暂停'
    } finally {
      state.running = false; state.activeFiles = {}; state.activeBytes = {}
    }
  }

  async function cancel() {
    pause()
    if (!state.upload) return
    try { state.upload = await api.cancel(state.upload.id); state.phase = '上传已取消'; state.error = '' }
    catch (error) { state.error = getApiErrorMessage(error, '取消失败，请重试') }
  }
  function dispose() { disposed = true; loadVersion++; pause() }
  return { state, choose, load, run, pause, reset, cancel, dispose }
}
