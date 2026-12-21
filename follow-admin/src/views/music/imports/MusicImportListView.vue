<template>
  <div class="music-import-page admin-list-page">
    <section class="source-status" :class="{ 'source-status--ready': sourceReady }">
      <div class="source-status__signal" aria-hidden="true"></div>
      <div class="source-status__copy">
        <span class="eyebrow">SERVER SOURCE</span>
        <strong>{{ sourceStatusTitle }}</strong>
        <p>{{ sourceStatusDescription }}</p>
      </div>
      <div class="source-status__actions">
        <el-button
          type="primary"
          :disabled="!capabilities?.canUpload"
          @click="router.push({ name: 'MusicImportFolderUpload' })"
        >
          上传电脑文件夹
        </el-button>
        <el-button
          type="primary"
          :disabled="!sourceReady"
          @click="router.push({ name: 'MusicImportCreate' })"
        >
          扫描服务器目录
        </el-button>
      </div>
    </section>

    <div v-if="errorMessage" class="inline-notice inline-notice--danger" role="alert">
      <span>{{ errorMessage }}</span>
      <el-button link type="danger" @click="loadBatches()">重试</el-button>
    </div>

    <el-card class="operations-panel admin-list-card">
      <div class="panel-toolbar">
        <div>
          <span class="eyebrow">IMPORT OPERATIONS</span>
          <h2>任务队列</h2>
        </div>
        <div class="toolbar-actions">
          <span v-if="pollingActive" class="poll-indicator" role="status" aria-live="polite">
            <span class="poll-indicator__dot" aria-hidden="true"></span>
            每 5 秒自动刷新
          </span>
          <el-select
            v-model="statusFilter"
            clearable
            placeholder="全部状态"
            aria-label="按任务状态筛选"
            @change="handleFilterChange"
          >
            <el-option
              v-for="option in statusOptions"
              :key="option.value"
              :label="option.label"
              :value="option.value"
            />
          </el-select>
          <el-button :loading="loading" @click="loadBatches()">刷新</el-button>
        </div>
      </div>

      <el-table
        height="100%"
        v-loading="loading"
        :data="batches"
        empty-text="暂无音乐导入任务"
        class="operations-table"
      >
        <el-table-column label="目录 / 任务" min-width="230">
          <template #default="{ row }">
            <button class="batch-link" type="button" @click="openDetail(row.id)">
              <strong>{{ displayBatchSource(row) }}</strong>
              <span>{{ shortId(row.id) }} · {{ formatDateTime(row.createdAt) }}</span>
            </button>
          </template>
        </el-table-column>
        <el-table-column label="状态" width="150">
          <template #default="{ row }">
            <el-tag :type="batchStatusTone(row.status)" effect="dark">
              {{ batchStatusLabel(row.status) }}
            </el-tag>
          </template>
        </el-table-column>
        <el-table-column label="进度" min-width="210">
          <template #default="{ row }">
            <div class="progress-cell">
              <div class="progress-cell__meta">
                <span>{{ completedMusicImportItems(row.progress) }} / {{ row.discoveredFileCount }} 个文件</span>
                <strong>{{ calculateMusicImportProgress(row) }}%</strong>
              </div>
              <progress
                :value="calculateMusicImportProgress(row)"
                max="100"
                :aria-label="`${displayBatchSource(row)} 导入进度`"
              ></progress>
            </div>
          </template>
        </el-table-column>
        <el-table-column label="结果" min-width="210">
          <template #default="{ row }">
            <div class="result-counts">
              <span class="result-counts__success">导入 {{ row.progress.imported }}</span>
              <span>去重 {{ row.progress.duplicate }}</span>
              <span :class="{ 'result-counts__danger': row.progress.failed > 0 }">
                失败 {{ row.progress.failed }}
              </span>
            </div>
          </template>
        </el-table-column>
        <el-table-column label="数据量" width="120">
          <template #default="{ row }">
            <span class="mono-value">{{ formatMusicImportBytes(row.totalBytes) }}</span>
          </template>
        </el-table-column>
        <el-table-column label="操作" width="200" fixed="right">
          <template #default="{ row }">
            <el-button link type="primary" @click="openDetail(row.id)">查看</el-button>
            <el-button
              v-if="row.folderUploadId"
              link
              type="primary"
              @click="router.push({ name: 'MusicImportFolderUpload', params: { uploadId: row.folderUploadId } })"
            >
              上传进度
            </el-button>
            <el-button
              v-if="row.status === 'awaitingReview'"
              link
              type="warning"
              @click="openReview(row.id)"
            >
              人工复核
            </el-button>
            <el-button
              v-else-if="canViewReviewLedger(row.status)"
              link
              type="info"
              @click="openReview(row.id)"
            >
              复核明细
            </el-button>
          </template>
        </el-table-column>
      </el-table>

      <AdminPagination
        v-model:current-page="pagination.page"
        v-model:page-size="pagination.pageSize"
        :total="pagination.total"
        @current-change="loadBatches()"
        @size-change="handlePageSizeChange"
      />
    </el-card>
  </div>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { ElMessage } from 'element-plus'
import musicImports from '@/api/musicImports'
import AdminPagination from '@/components/AdminPagination.vue'
import type {
  MusicImportBatchStatus,
  MusicImportBatchSummary,
  MusicImportCapabilities
} from '@/types/musicImport'
import {
  calculateMusicImportProgress,
  completedMusicImportItems,
  formatMusicImportBytes,
  musicImportBatchStatusLabels,
  musicImportBatchStatusTones
} from '@/types/musicImport'
import { getApiErrorMessage } from '@/utils/apiError'
import { formatDateTime } from '@/utils/formatters'
import { hasActiveMusicImportBatch } from '@/utils/musicImportReview'

const POLL_INTERVAL_MS = 5000

const router = useRouter()
const route = useRoute()
const loading = ref(false)
const batches = ref<MusicImportBatchSummary[]>([])
const capabilities = ref<MusicImportCapabilities | null>(null)
const errorMessage = ref('')
const pollingActive = ref(false)
let pollTimer: ReturnType<typeof setTimeout> | null = null
let disposed = false

function statusFromRoute(): MusicImportBatchStatus | '' {
  const value = String(route.query.status || '')
  return Object.prototype.hasOwnProperty.call(musicImportBatchStatusLabels, value)
    ? (value as MusicImportBatchStatus)
    : ''
}

const statusFilter = ref<MusicImportBatchStatus | ''>(statusFromRoute())
const pagination = reactive({ page: 1, pageSize: 20, total: 0 })
let batchRequest = 0

watch(() => route.query.status, () => {
  if (disposed) return
  statusFilter.value = statusFromRoute()
  pagination.page = 1
  void loadBatches()
})

const statusOptions = (Object.entries(musicImportBatchStatusLabels) as [MusicImportBatchStatus, string][])
  .map(([value, label]) => ({ value, label }))

const sourceReady = computed(() => Boolean(
  capabilities.value?.enabled &&
  capabilities.value?.canIngest &&
  capabilities.value.sourceAvailable
))

const sourceStatusTitle = computed(() => {
  if (!capabilities.value) return '正在检查导入能力'
  if (!capabilities.value.enabled) return '服务器目录扫描未启用'
  if (!capabilities.value.fingerprintAvailable) return '声学指纹服务未就绪'
  if (!capabilities.value.sourceAvailable) return '服务器尚未配置音乐目录'
  return capabilities.value.sourceAlias
    ? `已连接：${capabilities.value.sourceAlias}`
    : '服务器音乐目录已就绪'
})

const sourceStatusDescription = computed(() => {
  if (capabilities.value && !capabilities.value.fingerprintAvailable) {
    return `声学指纹不可用时禁止新建导入任务：${capabilities.value.fingerprintErrorCode || 'FINGERPRINT_UNAVAILABLE'}。`
  }
  if (!sourceReady.value) {
    return capabilities.value?.canUpload
      ? '可以直接上传电脑中的音乐文件夹；扫描服务器目录需要先配置只读音乐根目录。'
      : '服务器目录扫描需要先配置只读音乐根目录。'
  }
  return `源目录按服务器只读挂载契约提供；当前处理并发数为 ${capabilities.value?.processingConcurrency ?? 1}。`
})

function stopPolling() {
  pollingActive.value = false
  if (pollTimer !== null) {
    clearTimeout(pollTimer)
    pollTimer = null
  }
}

function syncPollingState() {
  if (disposed || document.hidden) {
    stopPolling()
    return
  }

  if (!hasActiveMusicImportBatch(batches.value)) {
    stopPolling()
    return
  }

  pollingActive.value = true
  if (pollTimer !== null) {
    clearTimeout(pollTimer)
  }
  pollTimer = setTimeout(() => {
    pollTimer = null
    if (!disposed && !document.hidden) {
      void loadBatches({ silent: true })
    }
  }, POLL_INTERVAL_MS)
}

function handleVisibilityChange() {
  if (document.hidden) {
    stopPolling()
  } else if (!disposed && hasActiveMusicImportBatch(batches.value)) {
    void loadBatches({ silent: true })
  }
}

function canViewReviewLedger(status: MusicImportBatchStatus): boolean {
  return ['readyToApply', 'applying', 'completed', 'completedWithErrors', 'failed'].includes(status)
}

async function loadCapabilities() {
  try {
    capabilities.value = await musicImports.getCapabilities()
  } catch (error) {
    ElMessage.error(getApiErrorMessage(error, '无法读取音乐导入能力'))
  }
}

async function loadBatches(options: { silent?: boolean } = {}) {
  if (!options.silent && pollTimer !== null) {
    clearTimeout(pollTimer)
    pollTimer = null
  }
  const request = ++batchRequest
  if (!options.silent) {
    loading.value = true
  }
  errorMessage.value = ''
  try {
    const response = await musicImports.listBatches({
      page: pagination.page,
      pageSize: pagination.pageSize,
      status: statusFilter.value || undefined
    })
    if (request !== batchRequest || disposed) return
    batches.value = response.batches
    pagination.total = response.totalCount
    syncPollingState()
  } catch (error) {
    if (request !== batchRequest || disposed) return
    errorMessage.value = getApiErrorMessage(error, '导入任务加载失败，请稍后重试')
    stopPolling()
  } finally {
    if (request === batchRequest) loading.value = false
  }
}

function handleFilterChange() {
  void router.replace({ query: { ...route.query, status: statusFilter.value || undefined } })
}

function handlePageSizeChange(size: number) {
  pagination.pageSize = size
  pagination.page = 1
  void loadBatches()
}

function openDetail(batchId: string) {
  void router.push({ name: 'MusicImportDetail', params: { jobId: batchId } })
}

function openReview(batchId: string) {
  void router.push({ name: 'MusicImportReview', params: { jobId: batchId } })
}

function shortId(batchId: string): string {
  return batchId.slice(0, 8).toUpperCase()
}

function displayDirectory(relativeDirectory: string): string {
  return relativeDirectory || '挂载根目录'
}

function displayBatchSource(value: MusicImportBatchSummary): string {
  return value.sourceKind === 'browserStaging'
    ? (value.folderUploadId ? `文件夹上传：${value.relativeDirectory}` : '浏览器上传暂存')
    : displayDirectory(value.relativeDirectory)
}

function batchStatusLabel(status: MusicImportBatchStatus): string {
  return musicImportBatchStatusLabels[status]
}

function batchStatusTone(status: MusicImportBatchStatus) {
  return musicImportBatchStatusTones[status]
}

onMounted(() => {
  document.addEventListener('visibilitychange', handleVisibilityChange)
  void Promise.all([loadCapabilities(), loadBatches()])
})

onBeforeUnmount(() => {
  disposed = true
  batchRequest += 1
  document.removeEventListener('visibilitychange', handleVisibilityChange)
  stopPolling()
})
</script>

<style scoped>
.music-import-page {
  display: flex;
  gap: 20px;
}

.source-status {
  display: grid;
  grid-template-columns: auto minmax(0, 1fr) auto;
  align-items: center;
  gap: 16px;
  padding: 18px 20px;
  color: var(--text-primary);
  background: var(--bg-panel);
  border: 1px solid var(--border-notice-warning);
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-card);
  backdrop-filter: blur(18px);
  -webkit-backdrop-filter: blur(18px);
}

.source-status--ready {
  border-color: var(--border-notice-success);
}

.source-status__signal {
  width: 12px;
  height: 12px;
  background: var(--el-color-warning);
  border: 3px solid var(--bg-notice-warning);
  border-radius: 50%;
  box-shadow: 0 0 0 4px var(--bg-notice-warning);
}

.source-status--ready .source-status__signal {
  background: var(--el-color-success);
  border-color: var(--bg-notice-success);
  box-shadow: 0 0 0 4px var(--bg-notice-success);
}

.source-status__copy {
  display: grid;
  gap: 4px;
}

.source-status__actions {
  display: flex;
  gap: 8px;
  flex-wrap: wrap;
}

.source-status__actions .el-button {
  margin-left: 0;
}

.source-status__copy strong {
  font-size: 16px;
  color: var(--text-primary);
}

.source-status__copy p {
  margin: 0;
  color: var(--text-secondary);
  font-size: 13px;
}

.operations-panel :deep(.el-card__body) {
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

.panel-toolbar h2 {
  margin: 4px 0 0;
  color: var(--text-primary);
  font-size: 20px;
}

.toolbar-actions {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}

.toolbar-actions :deep(.el-select) {
  width: 170px;
}

.poll-indicator {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 10px;
  border-radius: 999px;
  background: var(--bg-notice-success);
  border: 1px solid var(--border-notice-success);
  color: var(--text-success);
  font: 12px/1.2 'SF Mono', ui-monospace, monospace;
}

.poll-indicator__dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: currentColor;
}

.batch-link {
  display: grid;
  gap: 5px;
  padding: 4px 0;
  color: var(--text-primary);
  text-align: left;
  background: none;
  border: 0;
  cursor: pointer;
}

.batch-link:hover strong {
  color: var(--text-accent);
}

.batch-link span,
.mono-value {
  color: var(--text-muted);
  font: 12px/1.4 'SF Mono', ui-monospace, monospace;
}

.progress-cell {
  display: grid;
  gap: 7px;
}

.progress-cell__meta {
  display: flex;
  justify-content: space-between;
  gap: 12px;
  color: var(--text-secondary);
  font-size: 12px;
}

.progress-cell__meta strong {
  color: var(--text-primary);
  font-variant-numeric: tabular-nums;
}

progress {
  width: 100%;
  height: 7px;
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

.result-counts {
  display: flex;
  flex-wrap: wrap;
  gap: 4px 12px;
  color: var(--text-secondary);
  font-size: 12px;
}

.result-counts__success {
  color: var(--text-success);
}

.result-counts__danger {
  color: var(--text-danger);
}

@media (max-width: 767px) {
  .source-status {
    grid-template-columns: auto minmax(0, 1fr);
  }

  .source-status__actions {
    grid-column: 1 / -1;
  }

  .source-status__actions .el-button {
    width: 100%;
  }

  .panel-toolbar {
    align-items: stretch;
    flex-direction: column;
  }

  .toolbar-actions,
  .toolbar-actions :deep(.el-select) {
    width: 100%;
  }

  .toolbar-actions .el-button {
    flex: 0 0 auto;
  }
}
</style>
