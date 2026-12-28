<template>
  <div class="folder-page">
    <button class="back-link" type="button" :disabled="state.running" @click="router.push({ name: 'MusicImports' })">
      <el-icon><ArrowLeft /></el-icon>返回任务列表
    </button>
    <el-card class="operations-panel">
      <div class="folder-heading">
        <div><span class="eyebrow">FOLDER UPLOAD</span><h2>上传电脑中的音乐文件夹</h2></div>
        <el-tag v-if="state.upload" effect="dark">{{ statusLabel }}</el-tag>
      </div>
      <p class="folder-help">选择文件夹及其子目录中的音乐，上传到服务器后进行相似分析和人工复核。源文件会保留在电脑上。</p>
      <div v-if="capabilityError || (capabilities && !capabilities.canUpload)" class="inline-notice inline-notice--danger" role="alert">
        <span>{{ capabilityError || '上传或音频分析服务未就绪，请稍后重试。' }}</span>
        <el-button link @click="loadCapabilities">重新检查</el-button>
      </div>
      <div v-if="state.error || selectionError" class="inline-notice inline-notice--danger" role="alert">{{ selectionError || state.error }}</div>
      <input ref="picker" class="folder-picker" type="file" webkitdirectory multiple
        accept=".mp3,.flac,.wav,.aac,.ogg,.m4a,.opus,.aiff,.aif,.lrc" aria-label="选择电脑中的音乐文件夹" @change="chooseFolder" />
      <div class="folder-selection">
        <el-icon><FolderOpened /></el-icon>
        <div><strong>{{ state.folderName || '尚未选择文件夹' }}</strong>
          <p v-if="state.selectedCount">{{ state.selectedCount }} 个音乐文件 · {{ formatMusicImportBytes(state.selectedBytes) }}<span v-if="state.ignoredCount"> · 已忽略 {{ state.ignoredCount }} 个非音乐文件</span></p>
          <p v-else-if="state.upload">重新选择原文件夹即可校验文件并继续上传。</p>
          <p v-else>支持 MP3、FLAC、WAV、AAC、OGG、M4A、OPUS、AIFF 及同名 .lrc 歌词；每批最多 100GB。</p>
        </div>
        <el-button :disabled="state.running || state.loading || terminal || !capabilities?.canUpload" @click="picker?.click()">
          {{ state.upload ? '重新选择原文件夹' : '选择文件夹' }}
        </el-button>
      </div>
      <div v-if="state.upload || state.selectedCount" class="upload-progress" aria-live="polite">
        <div class="progress-meta"><span>{{ state.phase || '准备上传' }}</span><strong>{{ percent }}%</strong></div>
        <progress :value="transferredBytes" :max="totalBytes || 1" aria-label="文件夹上传进度"></progress>
        <div class="progress-meta"><span>{{ formatMusicImportBytes(transferredBytes) }} / {{ formatMusicImportBytes(totalBytes) }}</span>
          <span>已完成 {{ state.completedFiles }} / {{ state.upload?.expectedFileCount || state.selectedCount }} 个文件</span>
        </div>
        <p v-if="state.running" class="folder-help">{{ speed > 0 ? `${formatMusicImportBytes(speed)}/秒` : '正在准备或校验文件…' }}</p>
        <ul v-if="Object.keys(state.activeFiles).length" class="active-files" aria-label="正在处理的文件">
          <li v-for="(path, id) in state.activeFiles" :key="id">{{ path }}</li>
        </ul>
      </div>
      <p class="folder-help">上传期间请保持页面打开、电脑运行。断网或刷新后可重新选择原文件夹续传；上传完成后可以关闭页面，服务器会继续分析。</p>
      <p v-if="state.upload && !terminal" class="folder-help">未完成上传的内容保留至 {{ formatDateTime(state.upload.expiresAt, 'full') }}，继续上传会延长保留时间。</p>
      <div class="folder-actions">
        <el-button v-if="state.upload?.status === 'paused'" type="primary" :loading="resuming" :disabled="state.running || cancelling" @click="resumeBatch">恢复分析任务</el-button>
        <el-button v-if="state.running" @click="uploader.pause">暂停上传</el-button>
        <el-button v-else-if="!terminal && !state.missing && !loadFailed" type="primary" :disabled="!canStart" @click="startUpload">
          {{ state.upload ? '继续上传' : '开始上传' }}
        </el-button>
        <el-button v-if="loadFailed" type="primary" @click="loadUpload(String(route.params.uploadId))">重新加载</el-button>
        <el-button v-if="state.upload && !terminal" type="danger" plain :loading="cancelling" @click="cancelUpload">取消任务</el-button>
        <el-button v-if="state.upload" :disabled="state.running" @click="openBatch">查看分析任务</el-button>
        <el-button v-if="terminal || state.missing" type="primary" :disabled="state.running || cancelling" @click="newTask">
          {{ state.missing ? '开始新的上传任务' : '上传另一个文件夹' }}
        </el-button>
      </div>
    </el-card>
  </div>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { onBeforeRouteLeave, useRoute, useRouter } from 'vue-router'
import { ElMessageBox } from 'element-plus'
import { ArrowLeft, FolderOpened } from '@element-plus/icons-vue'
import api from '@/api'
import musicImports from '@/api/musicImports'
import { createFolderUploadApi } from '@/api/musicImportFolderUploadClient'
import { createFolderUploader } from '@/utils/folderUpload'
import { getApiErrorMessage } from '@/utils/apiError'
import { formatDateTime } from '@/utils/formatters'
import { createRequestId } from '@/utils/requestId'
import { formatMusicImportBytes } from '@/types/musicImport'
import type { MusicImportCapabilities } from '@/types/musicImport'
import { useAuthStore } from '@/stores/auth'

const router = useRouter()
const route = useRoute()
const auth = useAuthStore()
const picker = ref<HTMLInputElement | null>(null)
const capabilities = ref<MusicImportCapabilities | null>(null)
const capabilityError = ref('')
const selectionError = ref('')
const cancelling = ref(false)
const resuming = ref(false)
const speed = ref(0)
const draftKey = `follow.folder-upload.draft.${auth.user?.id || 'admin'}`
let clientRequestId = createRequestId()
let disposed = false
const uploader = createFolderUploader(createFolderUploadApi(api), async upload => {
  await router.replace({ name: 'MusicImportFolderUpload', params: { uploadId: upload.id } })
  saveDraft({ clientRequestId, uploadId: upload.id })
})
const state = uploader.state
const totalBytes = computed(() => state.upload?.totalBytes || state.selectedBytes)
const transferredBytes = computed(() => Math.min(totalBytes.value, state.uploadedBytes + Object.values(state.activeBytes).reduce((sum, bytes) => sum + bytes, 0)))
const percent = computed(() => totalBytes.value ? Math.round(transferredBytes.value * 100 / totalBytes.value) : 0)
const terminal = computed(() => Boolean(state.upload && ['completed', 'cancelled', 'expired'].includes(state.upload.status)))
const loadFailed = computed(() => Boolean(route.params.uploadId && !state.upload && !state.loading && !state.missing))
const canStart = computed(() => Boolean(capabilities.value?.canUpload && state.selectedCount && !selectionError.value && !state.loading && !cancelling.value &&
  (!route.params.uploadId || state.upload) && state.upload?.status !== 'paused' && !terminal.value))
const statusLabel = computed(() => {
  switch (state.upload?.status) {
    case 'completed': return '上传完成'
    case 'cancelled': return '已取消'
    case 'expired': return '已过期'
    case 'paused': return '分析任务已暂停'
    default: return state.running ? '正在上传' : '等待继续上传'
  }
})

async function loadCapabilities() {
  capabilityError.value = ''
  try { const result = await musicImports.getCapabilities(); if (!disposed) capabilities.value = result }
  catch (error) { if (!disposed) capabilityError.value = getApiErrorMessage(error, '无法检查上传能力') }
}
function chooseFolder(event: Event) {
  const input = event.target as HTMLInputElement
  try {
    if (!input.files?.length) return
    uploader.choose(Array.from(input.files), capabilities.value?.maximumUploadFileBytes || 2 * 1024 ** 3)
    selectionError.value = ''
  } catch (error) { selectionError.value = getApiErrorMessage(error, '无法选择文件夹') }
  finally { input.value = '' }
}
async function startUpload() {
  if (!canStart.value) return
  if (!crypto.subtle) {
    selectionError.value = '当前地址无法校验文件，请通过 HTTPS 或 localhost 打开网页后上传。'
    return
  }
  lastBytes = transferredBytes.value
  if (!state.upload) {
    try {
      const previous = JSON.parse(localStorage.getItem(draftKey) || 'null')
      if (previous?.clientRequestId && !previous.uploadId && previous.folderName === state.folderName && previous.fileCount === state.selectedCount && previous.totalBytes === state.selectedBytes) {
        clientRequestId = previous.clientRequestId
      }
    } catch { /* Ignore a damaged local draft; durable server state remains authoritative. */ }
    saveDraft({ clientRequestId, folderName: state.folderName, fileCount: state.selectedCount, totalBytes: state.selectedBytes })
  }
  await uploader.run(clientRequestId)
  if (state.upload?.status === 'completed') saveDraft(null)
}
function saveDraft(value: unknown) {
  try { if (value === null) localStorage.removeItem(draftKey); else localStorage.setItem(draftKey, JSON.stringify(value)) }
  catch { /* The URL and server task list also support recovery when browser storage is unavailable. */ }
}
async function cancelUpload() {
  const uploadId = state.upload?.id
  if (!uploadId) return
  try {
    await ElMessageBox.confirm('取消后会清理本任务的暂存文件。确认取消上传？', '取消上传', { type: 'warning', confirmButtonText: '取消任务', cancelButtonText: '保留任务' })
  } catch { return }
  cancelling.value = true
  try {
    await uploader.cancel()
    if (!terminal.value && state.error) {
      await loadUpload(uploadId)
    }
    if (terminal.value) saveDraft(null)
  } finally { cancelling.value = false }
}
function openBatch() { if (state.upload) void router.push({ name: 'MusicImportDetail', params: { jobId: state.upload.batchId } }) }
async function resumeBatch() {
  if (!state.upload || resuming.value) return
  resuming.value = true
  try { await musicImports.resume(state.upload.batchId); await loadUpload(state.upload.id) }
  catch (error) { state.error = getApiErrorMessage(error, '任务正在暂停或暂时无法恢复，请稍后重试') }
  finally { resuming.value = false }
}
async function loadUpload(id: string) {
  await uploader.load(id)
  if (disposed) return
  if (terminal.value || state.missing) saveDraft(null)
}
async function newTask() {
  uploader.reset(); clientRequestId = createRequestId(); saveDraft(null)
  await router.replace({ name: 'MusicImportFolderUpload' })
}
watch(() => route.params.uploadId, value => {
  if (value && value !== state.upload?.id) void loadUpload(String(value))
  else if (!value && state.upload && !state.running) uploader.reset()
})
let lastBytes = 0
const speedTimer = setInterval(() => {
  const now = transferredBytes.value
  speed.value = state.running ? Math.max(0, now - lastBytes) : 0
  lastBytes = now
}, 1000)
const beforeUnload = (event: BeforeUnloadEvent) => { if (state.running) { event.preventDefault(); event.returnValue = '' } }
onBeforeRouteLeave(async (to) => {
  if (!state.running || to.name === 'MusicImportFolderUpload' || !auth.isAuthenticated) return true
  try {
    await ElMessageBox.confirm(
      '文件夹仍在上传中，离开当前页面会中断本次上传，之后可重新选择原文件夹续传。确认离开？',
      '上传尚未完成',
      { type: 'warning', confirmButtonText: '确认离开', cancelButtonText: '继续上传' }
    )
    return true
  } catch {
    return false
  }
})
onMounted(async () => {
  window.addEventListener('beforeunload', beforeUnload)
  void loadCapabilities()
  const id = route.params.uploadId
  if (id) await loadUpload(String(id))
  else {
    try {
      const draft = JSON.parse(localStorage.getItem(draftKey) || 'null')
      if (draft?.uploadId) await router.replace({ name: 'MusicImportFolderUpload', params: { uploadId: draft.uploadId } })
    } catch { /* A new upload can be created without a local draft. */ }
  }
})
onBeforeUnmount(() => { disposed = true; clearInterval(speedTimer); window.removeEventListener('beforeunload', beforeUnload); uploader.dispose() })
</script>

<style scoped>
.folder-page { display: grid; gap: 24px; max-width: 1000px; margin: 0 auto; }
.operations-panel :deep(.el-card__body) { padding: 28px; }
.folder-heading, .folder-selection, .progress-meta, .folder-actions { display: flex; align-items: center; justify-content: space-between; gap: 16px; }
.folder-heading h2 { margin: 8px 0 0; font-size: 25px; }
.folder-help { color: var(--el-text-color-secondary); line-height: 1.7; font-size: 13px; }
.folder-picker { display: none; }
.folder-selection { margin: 24px 0; padding: 22px; border: 1px solid var(--el-border-color-light); border-radius: 14px; }
.folder-selection > .el-icon { font-size: 28px; color: var(--el-color-primary); }
.folder-selection > div { flex: 1; min-width: 0; }
.folder-selection strong, .active-files li { overflow-wrap: anywhere; }
.folder-selection p { margin: 8px 0 0; color: var(--el-text-color-secondary); font-size: 13px; }
.upload-progress { display: grid; gap: 12px; padding: 20px 0; }
.upload-progress progress { width: 100%; height: 12px; accent-color: var(--el-color-primary); }
.progress-meta { font-size: 13px; color: var(--el-text-color-secondary); flex-wrap: wrap; }
.active-files { max-height: 25dvh; overflow-y: auto; margin: 0; padding-left: 20px; color: var(--el-text-color-secondary); font-size: 13px; line-height: 1.8; }
.folder-actions { justify-content: flex-end; flex-wrap: wrap; margin-top: 24px; }
.inline-notice { margin-top: 16px; }
@media (max-width: 640px) { .operations-panel :deep(.el-card__body) { padding: 20px; } .folder-selection { flex-wrap: wrap; padding: 16px; } .folder-selection > div { flex-basis: 75%; } .folder-selection > .el-button { width: 100%; } .folder-heading { align-items: flex-start; } .folder-heading h2 { font-size: 21px; } .folder-actions > .el-button { flex: 1; margin-left: 0; } }
</style>
