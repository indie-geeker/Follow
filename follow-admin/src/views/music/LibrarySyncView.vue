<template>
  <div class="library-sync-page admin-list-page">
    <div class="page-header">
      <p class="page-subtitle" v-if="status">
        {{ status.sourceAlias }} · {{ status.sourceAvailable ? '目录可读' : '目录不可读' }}
        · {{ status.totalDirectTracks }} 首，{{ status.missingTracks }} 首缺失
      </p>
      <div class="sync-actions">
        <el-button @click="load()" :loading="loading">刷新</el-button>
        <el-button :disabled="busy" @click="sync(false, false, true)">全量校验扫描</el-button>
        <el-button :disabled="busy" @click="confirmSync(true)">强制以文件标签覆盖</el-button>
        <el-button type="primary" :disabled="busy" @click="sync(false)">增量同步</el-button>
        <el-button
          v-if="status?.latestRun?.missingCircuitBreakerTripped"
          type="danger"
          plain
          :disabled="busy"
          @click="confirmSync(false)"
        >
          确认缺失并重试
        </el-button>
      </div>
    </div>
    <p class="sync-hint">
      增量同步与全量校验均保留手工编辑的标题、艺术家和专辑；强制覆盖会重读全部标签与内嵌/目录封面，并解除手工锁定。
    </p>
    <p v-if="error" class="inline-notice inline-notice--danger" role="alert">{{ error }}</p>
    <p v-else-if="status?.isRunning || status?.latestRun?.status === 'queued'" class="sync-running" role="status">
      正在扫描音乐目录…
    </p>
    <section v-if="trackedRun" class="tracked-run-card" aria-live="polite">
      <div class="tracked-run-card__head">
        <div>
          <strong>同步任务 · {{ labels[trackedRun.status] ?? trackedRun.status }}</strong>
          <code class="tracked-run-card__id">{{ trackedRun.id }}</code>
        </div>
        <el-button link @click="dismissTrackedRun">关闭详情</el-button>
      </div>
      <p v-if="trackedRun.errorSummary" class="tracked-run-card__error">{{ trackedRun.errorSummary }}</p>
      <p v-if="trackedRun.status === 'completed' || trackedRun.status === 'running'" class="tracked-run-card__stats">
        扫描 {{ trackedRun.scannedFiles }} 项 · 新增 {{ trackedRun.addedTracks }} 首，更新 {{ trackedRun.updatedTracks }} 首，移动 {{ trackedRun.movedTracks }} 首，缺失 {{ trackedRun.markedMissingTracks }} 首，失败 {{ trackedRun.failedFiles }} 项。
      </p>
    </section>
    <el-card class="admin-list-card">
      <el-table
        height="100%"
        row-key="id"
        v-loading="loading"
        :data="runs"
        empty-text="暂无同步记录"
        class="custom-table"
      >
        <el-table-column type="expand">
          <template #default="{ row }">
            <div class="failure-expand">
              <p v-if="!row.fileFailures?.length">没有文件失败明细。</p>
              <template v-else>
                <p>显示 {{ row.fileFailures.length }} / {{ row.failedFiles }} 个失败文件</p>
                <ul>
                  <li v-for="file in row.fileFailures" :key="file.relativePath">
                    <code>{{ file.relativePath }}</code> · {{ file.reason }}
                  </li>
                </ul>
              </template>
            </div>
          </template>
        </el-table-column>
        <el-table-column label="时间" min-width="165">
          <template #default="{ row }">{{ formatDateTime(row.createdAt, 'full') }}</template>
        </el-table-column>
        <el-table-column label="方式" min-width="150">
          <template #default="{ row }">
            <div class="run-mode-tags">
              <el-tag size="small" type="info">{{ triggerLabels[row.trigger] ?? row.trigger }}</el-tag>
              <el-tag v-if="row.overwriteMetadata" size="small" type="warning">覆盖标签</el-tag>
              <el-tag v-else-if="row.fullRescan" size="small">全量校验</el-tag>
              <el-tag v-if="row.missingCircuitBreakerTripped" size="small" type="danger">已熔断</el-tag>
            </div>
          </template>
        </el-table-column>
        <el-table-column label="状态" min-width="100">
          <template #default="{ row }">
            <el-button link type="primary" @click="trackRun(row.id)">
              {{ labels[row.status] ?? row.status }}
            </el-button>
          </template>
        </el-table-column>
        <el-table-column prop="scannedFiles" label="扫描" width="76" />
        <el-table-column prop="addedTracks" label="新增" width="72" />
        <el-table-column prop="updatedTracks" label="更新" width="72" />
        <el-table-column prop="movedTracks" label="移动" width="72" />
        <el-table-column prop="markedMissingTracks" label="缺失" width="72" />
        <el-table-column prop="restoredTracks" label="恢复" width="72" />
        <el-table-column prop="failedFiles" label="失败" width="72" />
        <el-table-column prop="errorSummary" label="错误详情" min-width="180" show-overflow-tooltip />
      </el-table>
      <AdminPagination
        v-model:current-page="page"
        v-model:page-size="pageSize"
        :total="total"
        @current-change="load()"
        @size-change="load(1)"
      />
    </el-card>
  </div>
</template>

<script setup lang="ts">
import { computed, onMounted, onBeforeUnmount, ref, watch } from 'vue'
import { isAxiosError } from 'axios'
import { useRoute, useRouter } from 'vue-router'
import api from '@/api'
import { ElMessageBox } from 'element-plus'
import AdminPagination from '@/components/AdminPagination.vue'
import { getApiErrorMessage } from '@/utils/apiError'
import { formatDateTime } from '@/utils/formatters'
import { createLatestRequestGate } from '@/utils/latestRequest'

interface SyncFileFailure {
  relativePath: string
  reason: string
}

interface SyncRun {
  id: string
  trigger: string
  fullRescan: boolean
  status: string
  scannedFiles: number
  addedTracks: number
  updatedTracks: number
  movedTracks: number
  markedMissingTracks: number
  restoredTracks: number
  ignoredFiles: number
  failedFiles: number
  errorSummary: string | null
  createdAt: string
  startedAt?: string | null
  completedAt?: string | null
  fileFailures?: SyncFileFailure[] | null
  overwriteMetadata?: boolean
  forceMissing?: boolean
  missingCircuitBreakerTripped?: boolean
}

interface SyncStatus {
  enabled: boolean
  sourceAlias: string
  sourceAvailable: boolean
  isRunning: boolean
  scanIntervalMinutes?: number
  totalDirectTracks: number
  missingTracks: number
  latestRun?: SyncRun | null
}

const route = useRoute()
const router = useRouter()
const trackedRunId = computed(() => typeof route.query.run === 'string' ? route.query.run : undefined)
const trackedRun = ref<SyncRun>()
const labels: Record<string, string> = {
  queued: '等待中', running: '扫描中', completed: '已完成', failed: '失败', cancelled: '已取消'
}
const triggerLabels: Record<string, string> = {
  Manual: '手动',
  Startup: '启动',
  Scheduled: '定时',
  manual: '手动',
  startup: '启动',
  scheduled: '定时'
}
const page = ref(1)
const pageSize = ref(20)
const total = ref(0)
const status = ref<SyncStatus>()
const runs = ref<SyncRun[]>([])
const error = ref('')
const loading = ref(false)
const requesting = ref(false)
const busy = computed(() =>
  !status.value?.sourceAvailable ||
  status.value.isRunning ||
  status.value.latestRun?.status === 'queued' ||
  requesting.value
)
const gate = createLatestRequestGate()
const activePollMs = 3000
const idlePollMs = 30000
let pollTimer: number | undefined
let fastPollUntil = 0
let disposed = false

function clearPollTimer() {
  if (pollTimer !== undefined) {
    window.clearTimeout(pollTimer)
    pollTimer = undefined
  }
}

function scheduleNextPoll() {
  clearPollTimer()
  if (disposed || document.hidden || !status.value?.enabled) return
  const fast = status.value.isRunning || status.value.latestRun?.status === 'queued' ||
    trackedRun.value?.status === 'queued' || trackedRun.value?.status === 'running' ||
    Date.now() < fastPollUntil
  pollTimer = window.setTimeout(() => {
    pollTimer = undefined
    if (!disposed && !document.hidden && !loading.value && status.value?.enabled) {
      void load()
    }
  }, fast ? activePollMs : idlePollMs)
}

function handleVisibilityChange() {
  if (document.hidden) {
    clearPollTimer()
  } else if (!loading.value && status.value?.enabled) {
    void load()
  }
}

async function dismissTrackedRun() {
  trackedRun.value = undefined
  const nextQuery = { ...route.query }
  delete nextQuery.run
  await router.replace({ query: nextQuery })
}

async function load(target = page.value) {
  page.value = target
  clearPollTimer()
  const request = gate.begin()
  loading.value = true
  try {
    const id = trackedRunId.value
    const [nextStatus, history] = await Promise.all([
      api.get<SyncStatus>('/api/admin/library/sync/status'),
      api.get<{ runs: SyncRun[]; totalCount: number }>('/api/admin/library/sync/runs', {
        params: { page: target, pageSize: pageSize.value }
      })
    ])
    if (!gate.isLatest(request)) return
    status.value = nextStatus.data
    runs.value = history.data.runs
    total.value = history.data.totalCount
    error.value = ''
    if (id && (trackedRun.value?.id !== id || ['queued', 'running'].includes(trackedRun.value.status))) {
      try {
        const result = await api.get<SyncRun>(`/api/admin/library/sync/runs/${encodeURIComponent(id)}`)
        if (gate.isLatest(request)) trackedRun.value = result.data
      } catch (runErr) {
        if (!gate.isLatest(request)) return
        if (isAxiosError(runErr) && runErr.response?.status === 404) {
          trackedRun.value = undefined
          error.value = '指定的同步任务不存在或已清理。'
          const nextQuery = { ...route.query }
          delete nextQuery.run
          void router.replace({ query: nextQuery })
        } else {
          throw runErr
        }
      }
    }
  } catch (err) {
    if (gate.isLatest(request)) error.value = getApiErrorMessage(err, '无法读取曲库同步状态')
  } finally {
    if (gate.isLatest(request)) {
      loading.value = false
      scheduleNextPoll()
    }
  }
}

async function confirmSync(overwriteMetadata: boolean) {
  try {
    await ElMessageBox.confirm(
      overwriteMetadata
        ? '重新读取全部文件标签与内嵌/目录封面，覆盖手工编辑的标题、艺术家、专辑和封面，并解除手工锁定。'
        : '确认挂载可读且文件确实已移除。本次同步会按实际扫描结果标记缺失。',
      overwriteMetadata ? '确认覆盖手工元数据' : '确认本次缺失标记',
      { type: 'warning', confirmButtonText: '确认执行' }
    )
  } catch {
    return
  }
  if (!busy.value) await sync(overwriteMetadata, !overwriteMetadata, overwriteMetadata)
}

async function trackRun(id: string) {
  await router.replace({ query: { ...route.query, run: id } })
}

async function sync(overwriteMetadata: boolean, confirmMissing = false, fullRescan = overwriteMetadata) {
  requesting.value = true
  try {
    const result = await api.post<SyncRun>('/api/admin/library/sync', { fullRescan, overwriteMetadata, confirmMissing })
    page.value = 1
    fastPollUntil = Date.now() + 15000
    trackedRun.value = result.data
    await trackRun(result.data.id)
    if (!disposed) await load(1)
  } catch (err) {
    error.value = getApiErrorMessage(err, '无法启动曲库同步')
  } finally {
    requesting.value = false
  }
}

watch(trackedRunId, () => {
  if (disposed) return
  trackedRun.value = undefined
  void load()
})

onMounted(() => {
  document.addEventListener('visibilitychange', handleVisibilityChange)
  void load()
})

onBeforeUnmount(() => {
  disposed = true
  clearPollTimer()
  document.removeEventListener('visibilitychange', handleVisibilityChange)
  gate.invalidate()
})
</script>

<style scoped>
.library-sync-page {
  gap: 14px;
}

.sync-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.sync-actions .el-button {
  margin-left: 0;
}

.sync-hint {
  margin: 0;
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.6;
}

.sync-running {
  margin: 0;
  padding: 10px 14px;
  border-radius: var(--radius-md);
  color: var(--text-accent);
  background: var(--bg-accent-subtle);
  border: 1px solid var(--border-accent);
  font-size: 13px;
}

.tracked-run-card {
  display: grid;
  gap: 8px;
  padding: 14px 18px;
  border-radius: var(--radius-md);
  background: var(--bg-panel);
  border: 1px solid var(--border-color);
}

.tracked-run-card__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
}

.tracked-run-card__id {
  margin-left: 10px;
  color: var(--text-muted);
  font-size: 12px;
}

.tracked-run-card__error {
  margin: 0;
  color: var(--text-danger);
  font-size: 13px;
}

.tracked-run-card__stats {
  margin: 0;
  color: var(--text-secondary);
  font-size: 13px;
}

.run-mode-tags {
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
}

.failure-expand {
  padding: 8px 16px;
  color: var(--text-secondary);
  font-size: 13px;
}

.failure-expand ul {
  margin: 8px 0 0;
  padding-left: 18px;
  display: grid;
  gap: 4px;
}
</style>
