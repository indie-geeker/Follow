<template>
  <div class="detail-page">
    <div class="detail-nav">
      <button type="button" class="back-link" @click="router.push({ name: 'MusicImports' })">
        <el-icon><ArrowLeft /></el-icon>
        返回任务列表
      </button>
      <span class="poll-state" :class="{ 'poll-state--active': pollingActive }">
        <span aria-hidden="true"></span>
        {{ pollingStatusText }}
      </span>
    </div>

    <div v-if="pageError" class="inline-notice" role="alert">
      <span>{{ pageError }}</span>
      <el-button link type="danger" @click="retryLoadAll">重试</el-button>
    </div>

    <template v-if="batch">
      <section class="batch-hero">
        <div class="batch-hero__main">
          <span class="eyebrow">IMPORT JOB {{ shortId(batch.id) }}</span>
          <div class="title-line">
            <h2>{{ displayBatchSource(batch) }}</h2>
            <el-tag :type="musicImportBatchStatusTones[batch.status]" effect="dark">
              {{ musicImportBatchStatusLabels[batch.status] }}
            </el-tag>
          </div>
          <p>{{ batchSourceDescription }}</p>
        </div>
        <div class="batch-actions">
          <el-button v-if="batch.folderUploadId" @click="router.push({ name: 'MusicImportFolderUpload', params: { uploadId: batch.folderUploadId } })">
            查看 / 继续上传
          </el-button>
          <el-button v-if="batch.status === 'awaitingReview' && batch.discoveredFileCount === 1 && batch.progress.failed === 0"
            :loading="quickApplying" :disabled="Boolean(activeAction)" @click="quickApplySingle">
            无冲突时快速入库
          </el-button>
          <el-button
            v-if="batch.status === 'awaitingReview'"
            type="primary"
            @click="router.push({ name: 'MusicImportReview', params: { jobId: batch.id } })"
          >
            进入人工复核
          </el-button>
          <el-button
            v-else-if="hasReviewLedger"
            @click="router.push({ name: 'MusicImportReview', params: { jobId: batch.id } })"
          >
            查看复核明细
          </el-button>
          <el-button
            v-for="action in availableActions"
            :key="action"
            :type="action === 'cancel' ? 'danger' : 'primary'"
            :plain="action === 'cancel'"
            :loading="activeAction === action"
            :disabled="Boolean(activeAction) || quickApplying"
            @click="runAction(action)"
          >
            {{ actionLabels[action] }}
          </el-button>
        </div>

        <div class="hero-progress">
          <div class="hero-progress__meta">
            <span>{{ completedItems }} / {{ batch.discoveredFileCount }} 个文件已处理</span>
            <strong>{{ progress }}%</strong>
          </div>
          <progress :value="progress" max="100" aria-label="导入任务完成进度"></progress>
          <div class="hero-progress__bytes">
            {{ formatMusicImportBytes(batch.progress.processedBytes) }} / {{ formatMusicImportBytes(batch.totalBytes) }}
          </div>
        </div>
      </section>

      <section class="metric-strip" aria-label="导入结果摘要">
        <div class="metric metric--success">
          <span>IMPORTED</span>
          <strong>{{ batch.progress.imported }}</strong>
          <small>成功导入</small>
        </div>
        <div class="metric metric--duplicate">
          <span>DEDUPED</span>
          <strong>{{ batch.progress.duplicate }}</strong>
          <small>重复跳过</small>
        </div>
        <div class="metric">
          <span>SKIPPED</span>
          <strong>{{ batch.progress.skipped }}</strong>
          <small>策略跳过</small>
        </div>
        <div class="metric metric--danger">
          <span>FAILED</span>
          <strong>{{ batch.progress.failed }}</strong>
          <small>处理失败</small>
        </div>
      </section>

      <div v-if="batch.lastError" class="batch-error" role="alert">
        <strong>{{ batch.lastErrorCode || 'IMPORT_ERROR' }}</strong>
        <span>{{ batch.lastError }}</span>
      </div>

      <el-card class="items-panel">
        <div class="panel-toolbar">
          <div>
            <span class="eyebrow">FILE LEDGER</span>
            <h3>文件处理明细</h3>
          </div>
          <div class="toolbar-actions">
            <el-select
              v-model="itemStatusFilter"
              clearable
              placeholder="全部文件状态"
              aria-label="按文件状态筛选"
              @change="handleItemFilterChange"
            >
              <el-option
                v-for="option in itemStatusOptions"
                :key="option.value"
                :label="option.label"
                :value="option.value"
              />
            </el-select>
            <el-button :loading="itemsLoading" @click="loadItems">刷新明细</el-button>
          </div>
        </div>

        <el-table
          max-height="min(55dvh, 640px)"
          v-loading="itemsLoading"
          :data="items"
          empty-text="扫描后将在此显示文件"
          class="items-table"
        >
          <el-table-column label="相对路径" min-width="300">
            <template #default="{ row }">
              <div class="path-cell">
                <strong>{{ row.originalFileName }}</strong>
                <span :title="row.relativePath">{{ row.relativePath }}</span>
              </div>
            </template>
          </el-table-column>
          <el-table-column label="状态" width="130">
            <template #default="{ row }">
              <el-tag :type="itemStatusTone(row.status)" size="small">
                {{ itemStatusLabel(row.status) }}
              </el-tag>
            </template>
          </el-table-column>
          <el-table-column label="大小" width="110">
            <template #default="{ row }">
              <span class="mono-value">{{ formatMusicImportBytes(row.sizeBytes) }}</span>
            </template>
          </el-table-column>
          <el-table-column label="尝试" width="80">
            <template #default="{ row }">
              <span class="mono-value">{{ row.attemptCount }}</span>
            </template>
          </el-table-column>
          <el-table-column label="结果 / 错误" min-width="240">
            <template #default="{ row }">
              <div v-if="row.errorMessage" class="item-error">
                <strong>{{ row.errorCode || 'FILE_ERROR' }}</strong>
                <span>{{ row.errorMessage }}</span>
              </div>
              <span v-else-if="row.trackId" class="track-result">曲目 {{ shortId(row.trackId) }}</span>
              <span v-else class="muted-value">—</span>
            </template>
          </el-table-column>
          <el-table-column label="更新时间" width="150">
            <template #default="{ row }">
              <span class="muted-value">{{ formatDateTime(row.updatedAt) }}</span>
            </template>
          </el-table-column>
        </el-table>

        <AdminPagination
          v-model:current-page="pagination.page"
          v-model:page-size="pagination.pageSize"
          :total="pagination.total"
          @current-change="() => loadItems()"
          @size-change="handlePageSizeChange"
        />
      </el-card>
    </template>

    <div v-else-if="loadingBatch" class="loading-shell" aria-live="polite">
      正在读取导入任务…
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { ElMessage, ElMessageBox } from 'element-plus'
import { ArrowLeft } from '@element-plus/icons-vue'
import musicImports, { getAvailableMusicImportActions } from '@/api/musicImports'
import AdminPagination from '@/components/AdminPagination.vue'
import type {
  MusicImportAction,
  MusicImportBatchDetail,
  MusicImportItem,
  MusicImportItemStatus
} from '@/types/musicImport'
import {
  calculateMusicImportProgress,
  completedMusicImportItems,
  formatMusicImportBytes,
  musicImportBatchStatusLabels,
  musicImportBatchStatusTones,
  musicImportItemStatusLabels,
  musicImportItemStatusTones
} from '@/types/musicImport'
import { getApiErrorMessage } from '@/utils/apiError'
import { formatDateTime } from '@/utils/formatters'
import { createLatestRequestGate } from '@/utils/latestRequest'

const route = useRoute()
const router = useRouter()
const batchId = computed(() => String(route.params.jobId ?? ''))
const batch = ref<MusicImportBatchDetail | null>(null)
const items = ref<MusicImportItem[]>([])
const loadingBatch = ref(false)
const itemsLoading = ref(false)
const pageError = ref('')
const activeAction = ref<MusicImportAction | null>(null)
const quickApplying = ref(false)
const itemStatusFilter = ref<MusicImportItemStatus | ''>('')
const pagination = reactive({ page: 1, pageSize: 20, total: 0 })
const pollTimer = ref<ReturnType<typeof setTimeout> | null>(null)
const pollingActive = ref(false)
const batchRequestGate = createLatestRequestGate()
const itemRequestGate = createLatestRequestGate()
let disposed = false

const actionLabels: Record<MusicImportAction, string> = {
  start: '开始相似分析',
  pause: '暂停分析',
  resume: '继续分析',
  cancel: '取消任务',
  retryFailures: '重试失败项'
}

const itemStatusOptions = (Object.entries(musicImportItemStatusLabels) as [MusicImportItemStatus, string][])
  .map(([value, label]) => ({ value, label }))

const progress = computed(() => batch.value
  ? calculateMusicImportProgress(batch.value)
  : 0)

const completedItems = computed(() => batch.value
  ? completedMusicImportItems(batch.value.progress)
  : 0)

const availableActions = computed(() => batch.value
  ? getAvailableMusicImportActions(batch.value.status, batch.value.progress.retryableFailed)
  : [])

const hasReviewLedger = computed(() => Boolean(
  batch.value &&
  ['readyToApply', 'applying', 'completed', 'completedWithErrors', 'failed'].includes(batch.value.status)
))

const batchSourceDescription = computed(() => batch.value?.sourceKind === 'browserStaging'
  ? '源文件来自浏览器上传暂存。应用决定前不会写入曲目库；取消任务会清理暂存文件。'
  : '源文件来自服务器只读挂载。取消任务只停止后续处理，已导入曲目会被保留。')

const pollingStatusText = computed(() => {
  if (pollingActive.value) return '每 3 秒同步服务器状态'
  if (batch.value && isTerminalStatus(batch.value.status)) return '任务已结束，自动同步已停止'
  return '自动同步已暂停'
})

async function loadBatch(showLoading = false) {
  const currentBatchId = batchId.value
  if (!currentBatchId) return
  const requestToken = batchRequestGate.begin()
  if (showLoading) loadingBatch.value = true
  try {
    const response = await musicImports.getBatch(currentBatchId)
    if (!batchRequestGate.isLatest(requestToken)) return

    batch.value = response
    pageError.value = ''
    if (isTerminalStatus(batch.value.status)) stopPolling()
  } catch (error) {
    if (!batchRequestGate.isLatest(requestToken)) return
    pageError.value = getApiErrorMessage(error, '导入任务状态加载失败')
  } finally {
    if (batchRequestGate.isLatest(requestToken)) loadingBatch.value = false
  }
}

async function loadItems(silent = false) {
  const currentBatchId = batchId.value
  if (!currentBatchId) return
  const requestToken = itemRequestGate.begin()
  if (!silent) itemsLoading.value = true
  try {
    const response = await musicImports.listItems(currentBatchId, {
      page: pagination.page,
      pageSize: pagination.pageSize,
      status: itemStatusFilter.value || undefined
    })
    if (!itemRequestGate.isLatest(requestToken)) return

    items.value = response.items
    pagination.total = response.totalCount
  } catch (error) {
    if (!itemRequestGate.isLatest(requestToken)) return
    if (!silent) ElMessage.error(getApiErrorMessage(error, '文件明细加载失败'))
  } finally {
    if (itemRequestGate.isLatest(requestToken)) itemsLoading.value = false
  }
}

async function loadAll() {
  await Promise.all([loadBatch(true), loadItems()])
}

async function retryLoadAll() {
  await loadAll()
  if (!disposed) schedulePoll()
}

function handleItemFilterChange() {
  pagination.page = 1
  void loadItems()
}

function handlePageSizeChange(size: number) {
  pagination.pageSize = size
  pagination.page = 1
  void loadItems()
}

async function quickApplySingle() {
  const id = batchId.value
  try {
    await ElMessageBox.confirm('分析确认无冲突后，将锁定决定并提交这首曲目入库。', '确认快速入库', {
      type: 'warning',
      confirmButtonText: '确认入库'
    })
  } catch {
    return
  }

  if (id !== batchId.value || activeAction.value || quickApplying.value) return
  quickApplying.value = true
  try {
    const result = await musicImports.bulkDecide(id, 'createAllConflictFree', true)
    if (id !== batchId.value || disposed) return
    if (result.lockedForApply) ElMessage.success('曲目已提交入库')
    else ElMessage.warning('审核状态已变化，请刷新后重试')
    await loadAll()
    if (!disposed && id === batchId.value) schedulePoll()
  } catch (error) {
    if (id === batchId.value && !disposed) {
      ElMessage.error(getApiErrorMessage(error, '无法快速入库，请查看人工复核'))
    }
  } finally {
    if (id === batchId.value) quickApplying.value = false
  }
}

async function runAction(action: MusicImportAction) {
  if (activeAction.value) return

  if (action === 'cancel') {
    try {
      await ElMessageBox.confirm(
        '取消后将停止扫描和后续文件处理；已经成功导入的曲目会保留。是否继续？',
        '取消导入任务',
        { confirmButtonText: '确认取消', cancelButtonText: '返回', type: 'warning' }
      )
    } catch {
      return
    }
  }

  const currentBatchId = batchId.value
  stopPolling()
  invalidatePendingReads()
  activeAction.value = action
  try {
    if (action === 'start') await musicImports.start(currentBatchId)
    if (action === 'pause') await musicImports.pause(currentBatchId)
    if (action === 'resume') await musicImports.resume(currentBatchId)
    if (action === 'cancel') await musicImports.cancel(currentBatchId)
    if (action === 'retryFailures') await musicImports.retryFailures(currentBatchId)

    if (disposed || batchId.value !== currentBatchId) return
    invalidatePendingReads()
    ElMessage.success(`${actionLabels[action]}请求已提交`)
    await Promise.all([loadBatch(), loadItems()])
  } catch (error) {
    if (!disposed && batchId.value === currentBatchId) {
      ElMessage.error(getApiErrorMessage(error, `${actionLabels[action]}失败`))
    }
  } finally {
    if (batchId.value === currentBatchId) {
      activeAction.value = null
      if (!disposed && batch.value && !isTerminalStatus(batch.value.status)) schedulePoll()
    }
  }
}

function schedulePoll() {
  if (
    disposed ||
    pollingActive.value ||
    document.hidden ||
    !batch.value ||
    isTerminalStatus(batch.value.status) ||
    isIdleStatus(batch.value.status)
  ) return
  pollingActive.value = true
  scheduleNextPoll()
}

function scheduleNextPoll() {
  if (disposed || !pollingActive.value) return

  pollTimer.value = setTimeout(async () => {
    pollTimer.value = null
    await pollServerState()
    if (
      !disposed &&
      pollingActive.value &&
      !document.hidden &&
      batch.value &&
      !isTerminalStatus(batch.value.status) &&
      !isIdleStatus(batch.value.status)
    ) {
      scheduleNextPoll()
    } else {
      pollingActive.value = false
    }
  }, 3000)
}

async function pollServerState() {
  await Promise.all([loadBatch(), loadItems(true)])
}

function stopPolling() {
  pollingActive.value = false
  if (pollTimer.value) {
    clearTimeout(pollTimer.value)
    pollTimer.value = null
  }
}

function invalidatePendingReads() {
  batchRequestGate.invalidate()
  itemRequestGate.invalidate()
  loadingBatch.value = false
  itemsLoading.value = false
}

function isTerminalStatus(status: MusicImportBatchDetail['status']): boolean {
  return ['cancelled', 'completed', 'completedWithErrors', 'failed'].includes(status)
}

function isIdleStatus(status: MusicImportBatchDetail['status']): boolean {
  return ['ready', 'paused', 'awaitingReview'].includes(status)
}

function handleVisibilityChange() {
  if (document.hidden) {
    stopPolling()
  } else if (!disposed && batch.value && !isTerminalStatus(batch.value.status) && !isIdleStatus(batch.value.status)) {
    void pollServerState().then(() => {
      if (!disposed) schedulePoll()
    })
  }
}

function shortId(value: string): string {
  return value.slice(0, 8).toUpperCase()
}

function displayDirectory(relativeDirectory: string): string {
  return relativeDirectory || '挂载根目录'
}

function displayBatchSource(value: MusicImportBatchDetail): string {
  return value.sourceKind === 'browserStaging'
    ? (value.folderUploadId ? `文件夹上传：${value.relativeDirectory}` : '浏览器上传暂存')
    : displayDirectory(value.relativeDirectory)
}

function itemStatusLabel(status: MusicImportItemStatus): string {
  return musicImportItemStatusLabels[status]
}

function itemStatusTone(status: MusicImportItemStatus) {
  return musicImportItemStatusTones[status]
}

async function syncBatch(targetBatchId: string) {
  stopPolling()
  invalidatePendingReads()
  batch.value = null
  items.value = []
  pageError.value = ''
  activeAction.value = null
  quickApplying.value = false
  itemStatusFilter.value = ''
  pagination.page = 1
  pagination.total = 0
  if (!targetBatchId) return
  await loadAll()
  if (!disposed && batchId.value === targetBatchId) {
    schedulePoll()
  }
}

watch(batchId, (nextBatchId, previousBatchId) => {
  if (nextBatchId !== previousBatchId) {
    void syncBatch(nextBatchId)
  }
})

onMounted(() => {
  document.addEventListener('visibilitychange', handleVisibilityChange)
  void syncBatch(batchId.value)
})

onBeforeUnmount(() => {
  disposed = true
  document.removeEventListener('visibilitychange', handleVisibilityChange)
  stopPolling()
  invalidatePendingReads()
})
</script>

<style scoped>
.detail-page {
  display: grid;
  gap: 18px;
}

.detail-nav {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
}

.poll-state {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  color: var(--text-muted);
  font: 11px/1.2 'SF Mono', ui-monospace, monospace;
}

.poll-state span {
  width: 7px;
  height: 7px;
  background: var(--text-muted);
  border-radius: 50%;
}

.poll-state--active span {
  background: var(--el-color-success);
  box-shadow: 0 0 0 4px var(--bg-notice-success);
}

.inline-notice,
.batch-error {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
  padding: 12px 16px;
  color: var(--text-danger);
  background: var(--bg-notice-danger);
  border: 1px solid var(--border-notice-danger);
  border-radius: var(--radius-md);
}

.batch-hero {
  display: grid;
  grid-template-columns: minmax(0, 1fr) auto;
  gap: 20px 28px;
  padding: 26px;
  color: var(--text-primary);
  background: var(--bg-hero);
  border: 1px solid var(--border-accent);
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-card);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
}

.title-line {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 12px;
  margin: 6px 0 8px;
}

.title-line h2 {
  margin: 0;
  color: var(--text-primary);
  font-size: clamp(22px, 3vw, 30px);
  overflow-wrap: anywhere;
}

.batch-hero__main p {
  max-width: 720px;
  margin: 0;
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.6;
}

.batch-actions {
  display: flex;
  align-items: flex-start;
  flex-wrap: wrap;
  justify-content: flex-end;
  gap: 8px;
}

.batch-actions .el-button {
  margin: 0;
}

.hero-progress {
  display: grid;
  grid-column: 1 / -1;
  gap: 8px;
}

.hero-progress__meta {
  display: flex;
  justify-content: space-between;
  gap: 16px;
  color: var(--text-secondary);
  font-size: 13px;
}

.hero-progress__meta strong {
  color: var(--text-primary);
  font: 700 14px/1 'SF Mono', ui-monospace, monospace;
}

.hero-progress__bytes {
  color: var(--text-muted);
  font: 11px/1.2 'SF Mono', ui-monospace, monospace;
  text-align: right;
}

progress {
  width: 100%;
  height: 9px;
  overflow: hidden;
  appearance: none;
  background: var(--bg-progress-track);
  border: 0;
  border-radius: 999px;
}

progress::-webkit-progress-bar {
  background: var(--bg-progress-track);
}

progress::-webkit-progress-value {
  background: linear-gradient(90deg, #818cf8, #22d3ee);
  border-radius: 999px;
}

progress::-moz-progress-bar {
  background: linear-gradient(90deg, #818cf8, #22d3ee);
  border-radius: 999px;
}

.metric-strip {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  overflow: hidden;
  background: var(--bg-panel);
  border: 1px solid var(--border-color);
  border-radius: var(--radius-lg);
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
}

.metric {
  display: grid;
  gap: 4px;
  min-width: 0;
  padding: 18px 20px;
  border-right: 1px solid var(--border-subtle);
}

.metric:last-child {
  border-right: 0;
}

.metric > span {
  color: var(--text-muted);
  font: 700 10px/1 'SF Mono', ui-monospace, monospace;
  letter-spacing: 0.12em;
}

.metric strong {
  color: var(--text-primary);
  font: 700 26px/1.2 'SF Mono', ui-monospace, monospace;
}

.metric small {
  color: var(--text-secondary);
}

.metric--success strong {
  color: var(--text-success);
}

.metric--duplicate strong {
  color: var(--text-cyan);
}

.metric--danger strong {
  color: var(--text-danger);
}

.batch-error {
  justify-content: flex-start;
  align-items: baseline;
}

.batch-error strong {
  flex: 0 0 auto;
  font: 700 11px/1.2 'SF Mono', ui-monospace, monospace;
}

.items-panel {
  overflow: hidden;
  background: var(--bg-panel);
  border: 1px solid var(--border-color);
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-card);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
}

.items-panel :deep(.el-card__body) {
  padding: 0;
}

.panel-toolbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 18px;
  padding: 20px;
  border-bottom: 1px solid var(--border-subtle);
}

.panel-toolbar h3 {
  margin: 5px 0 0;
  color: var(--text-primary);
  font-size: 18px;
}

.toolbar-actions {
  display: flex;
  gap: 10px;
}

.toolbar-actions :deep(.el-select) {
  width: 180px;
}

.path-cell,
.item-error {
  display: grid;
  gap: 4px;
}

.path-cell strong {
  color: var(--text-primary);
}

.path-cell span {
  max-width: 460px;
  overflow: hidden;
  color: var(--text-muted);
  font: 11px/1.4 'SF Mono', ui-monospace, monospace;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.mono-value,
.muted-value {
  color: var(--text-muted);
  font: 12px/1.4 'SF Mono', ui-monospace, monospace;
}

.track-result {
  color: var(--text-success);
  font: 12px/1.4 'SF Mono', ui-monospace, monospace;
}

.item-error strong {
  color: var(--text-danger);
  font: 700 10px/1.2 'SF Mono', ui-monospace, monospace;
}

.item-error span {
  color: var(--text-danger);
  font-size: 12px;
}

.loading-shell {
  display: grid;
  place-items: center;
  min-height: 260px;
  color: var(--text-secondary);
  background: var(--bg-panel-subtle);
  border: 1px solid var(--border-color);
  border-radius: var(--radius-lg);
}

@media (max-width: 900px) {
  .batch-hero {
    grid-template-columns: 1fr;
  }

  .batch-actions {
    justify-content: flex-start;
  }

  .metric-strip {
    grid-template-columns: repeat(2, 1fr);
  }

  .metric:nth-child(2) {
    border-right: 0;
  }

  .metric:nth-child(-n + 2) {
    border-bottom: 1px solid var(--border-subtle);
  }
}

@media (max-width: 767px) {
  .detail-nav,
  .panel-toolbar {
    align-items: stretch;
    flex-direction: column;
  }

  .poll-state {
    align-self: flex-start;
  }

  .toolbar-actions,
  .toolbar-actions :deep(.el-select) {
    width: 100%;
  }

  .batch-hero {
    padding: 20px;
  }

  .batch-actions .el-button {
    flex: 1 1 auto;
  }
}
</style>
