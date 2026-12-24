<template>
  <div class="library-sync-page admin-list-page">
    <div class="page-header">
      <div class="sync-header-meta" v-if="status">
        <p class="page-subtitle">
          {{ status.sourceAlias }} · {{ sourceStateLabels[sourceState] }}
          · 共索引 {{ status.totalDirectTracks.toLocaleString('zh-CN') }} 首
          <template v-if="status.missingTracks > 0">
            （<el-button
              link
              type="warning"
              class="missing-inline-link"
              @click="router.push({ name: 'Tracks', query: { missing: 'only' } })"
            >缺失 {{ status.missingTracks.toLocaleString('zh-CN') }} 首</el-button>）
          </template>
          <template v-else>（缺失 0 首）</template>
          <template v-if="status.scanIntervalMinutes && status.scanIntervalMinutes > 0">
            · 每 {{ status.scanIntervalMinutes }} 分钟自动扫描
          </template>
        </p>
      </div>
      <div class="sync-actions">
        <el-button @click="load()" :loading="loading">刷新</el-button>
        <el-button :disabled="busy" @click="confirmFullRescan">全量校验扫描</el-button>
        <el-button :disabled="busy" @click="confirmOverwrite">强制以文件标签覆盖</el-button>
        <el-button type="primary" :loading="requesting" :disabled="busy" @click="sync(false)">增量同步</el-button>
        <el-button
          v-if="status?.latestRun?.missingCircuitBreakerTripped"
          type="danger"
          plain
          :disabled="busy"
          @click="confirmMissing"
        >
          确认 {{ status.latestRun.pendingMissingTracks || '' }} 首缺失并重试
        </el-button>
      </div>
    </div>
    <p class="sync-hint">
      增量同步与全量校验均保留手工编辑的标题、艺术家、专辑和手工上传的封面；强制覆盖会重读全部标签与内嵌/目录封面，并解除手工锁定。
    </p>
    <p v-if="status && sourceState === 'empty'" class="inline-notice inline-notice--danger" role="alert">
      音乐目录是空的，但曲库中仍有曲目，通常是外置硬盘未连接或未挂载。曲目不会被标记为缺失；请重新连接硬盘后点击刷新。
    </p>
    <p v-else-if="status && sourceState === 'unavailable'" class="inline-notice inline-notice--danger" role="alert">
      直读音乐目录当前不可访问或为符号链接，同步操作已禁用；请检查宿主机挂载路径后点击刷新。
    </p>
    <p v-if="error" class="inline-notice inline-notice--danger" role="alert">{{ error }}</p>
    <p v-else-if="status?.isRunning || status?.latestRun?.status === 'queued'" class="sync-running" role="status">
      正在后台扫描音乐目录（每 3 秒自动静默刷新进度）…
    </p>
    <section v-if="displayedTrackedRun" class="tracked-run-card" aria-live="polite">
      <div class="tracked-run-card__head">
        <div>
          <strong>同步任务 · {{ labels[displayedTrackedRun.status] ?? displayedTrackedRun.status }}</strong>
          <code class="tracked-run-card__id">{{ displayedTrackedRun.id }}</code>
          <span v-if="formatRunDuration(displayedTrackedRun)" class="tracked-run-card__duration">
            · 耗时 {{ formatRunDuration(displayedTrackedRun) }}
          </span>
        </div>
        <el-button v-if="trackedRunId" link @click="dismissTrackedRun">关闭详情</el-button>
      </div>
      <p v-if="displayedTrackedRun.errorSummary" class="tracked-run-card__error">{{ displayedTrackedRun.errorSummary }}</p>
      <p class="tracked-run-card__stats">
        扫描 {{ displayedTrackedRun.scannedFiles }} 项 · 忽略 {{ displayedTrackedRun.ignoredFiles }} 项 · 新增 {{ displayedTrackedRun.addedTracks }} 首 · 更新 {{ displayedTrackedRun.updatedTracks }} 首 · 移动 {{ displayedTrackedRun.movedTracks }} 首 · 缺失 {{ displayedTrackedRun.markedMissingTracks }} 首 · 恢复 {{ displayedTrackedRun.restoredTracks }} 首 · 失败 {{ displayedTrackedRun.failedFiles }} 项。
      </p>
      <p v-if="skippedMusicCount(displayedTrackedRun.ignoredGroups)" class="tracked-run-card__attention">
        有 {{ skippedMusicCount(displayedTrackedRun.ignoredGroups) }} 个音乐相关文件未收录，请查看下方原因。
      </p>
      <LibrarySyncRunDetails
        v-if="!['queued', 'running'].includes(displayedTrackedRun.status)"
        :run="displayedTrackedRun"
      />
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
              <LibrarySyncRunDetails :run="row" />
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
        <el-table-column label="耗时" width="82">
          <template #default="{ row }">{{ formatRunDuration(row) || '—' }}</template>
        </el-table-column>
        <el-table-column prop="scannedFiles" label="扫描" width="70" />
        <el-table-column label="忽略" width="66">
          <template #default="{ row }">
            <span :class="{ 'ignored-attention': skippedMusicCount(row.ignoredGroups) }">{{ row.ignoredFiles }}</span>
          </template>
        </el-table-column>
        <el-table-column prop="addedTracks" label="新增" width="66" />
        <el-table-column prop="updatedTracks" label="更新" width="66" />
        <el-table-column prop="movedTracks" label="移动" width="66" />
        <el-table-column prop="markedMissingTracks" label="缺失" width="66" />
        <el-table-column prop="restoredTracks" label="恢复" width="66" />
        <el-table-column prop="failedFiles" label="失败" width="66" />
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
import { computed, h, onMounted, onBeforeUnmount, ref, watch } from 'vue'
import { isAxiosError } from 'axios'
import { useRoute, useRouter } from 'vue-router'
import api from '@/api'
import { ElMessage, ElMessageBox } from 'element-plus'
import AdminPagination from '@/components/AdminPagination.vue'
import LibrarySyncRunDetails from '@/components/LibrarySyncRunDetails.vue'
import { getApiErrorMessage } from '@/utils/apiError'
import { formatDateTime } from '@/utils/formatters'
import { createLatestRequestGate } from '@/utils/latestRequest'
import { skippedMusicCount, sourceStateLabels, sourceStateOf, type IgnoredGroup } from '@/utils/librarySync'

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
  ignoredGroups?: IgnoredGroup[] | null
  pendingMissingTracks?: number
  pendingMissingPaths?: string[] | null
}

interface SyncStatus {
  enabled: boolean
  sourceAlias: string
  sourceAvailable: boolean
  sourceState?: string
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
const sourceState = computed(() => sourceStateOf(status.value))
// An empty folder stays syncable: the server refuses to mark anything missing until confirmed.
const busy = computed(() =>
  !status.value ||
  sourceState.value === 'unavailable' ||
  status.value.isRunning ||
  status.value.latestRun?.status === 'queued' ||
  requesting.value
)
const displayedTrackedRun = computed<SyncRun | undefined>(() => {
  if (trackedRun.value) return trackedRun.value
  const latest = status.value?.latestRun
  if (latest && (latest.status === 'queued' || latest.status === 'running')) {
    return latest
  }
  return undefined
})
const gate = createLatestRequestGate()
const activePollMs = 3000
const idlePollMs = 30000
let pollTimer: number | undefined
let fastPollUntil = 0
let disposed = false
let skipNextQueryWatch = false

function formatRunDuration(run: SyncRun): string {
  if (!run.startedAt) return ''
  const startMs = Date.parse(run.startedAt)
  const endMs = run.completedAt ? Date.parse(run.completedAt) : Date.now()
  if (!Number.isFinite(startMs) || !Number.isFinite(endMs) || endMs < startMs) return ''
  const seconds = Math.round((endMs - startMs) / 1000)
  if (seconds < 60) return `${seconds}秒`
  const mins = Math.floor(seconds / 60)
  const rem = seconds % 60
  return rem > 0 ? `${mins}分${rem}秒` : `${mins}分`
}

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
      void load(page.value, { silent: true })
    }
  }, fast ? activePollMs : idlePollMs)
}

function handleVisibilityChange() {
  if (document.hidden) {
    clearPollTimer()
  } else if (!loading.value && status.value?.enabled) {
    void load(page.value, { silent: true })
  }
}

async function dismissTrackedRun() {
  trackedRun.value = undefined
  skipNextQueryWatch = true
  const nextQuery = { ...route.query }
  delete nextQuery.run
  await router.replace({ query: nextQuery })
}

async function load(target = page.value, options: { silent?: boolean } = {}) {
  page.value = target
  clearPollTimer()
  const request = gate.begin()
  if (!options.silent) {
    loading.value = true
  }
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
      const matchedInPage = history.data.runs.find((item) => item.id === id)
      if (matchedInPage && !['queued', 'running'].includes(matchedInPage.status)) {
        trackedRun.value = matchedInPage
      } else {
        try {
          const result = await api.get<SyncRun>(`/api/admin/library/sync/runs/${encodeURIComponent(id)}`)
          if (gate.isLatest(request)) trackedRun.value = result.data
        } catch (runErr) {
          if (!gate.isLatest(request)) return
          if (isAxiosError(runErr) && runErr.response?.status === 404) {
            trackedRun.value = undefined
            error.value = '指定的同步任务不存在或已清理。'
            skipNextQueryWatch = true
            const nextQuery = { ...route.query }
            delete nextQuery.run
            void router.replace({ query: nextQuery })
          } else {
            throw runErr
          }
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

async function confirmFullRescan() {
  try {
    await ElMessageBox.confirm(
      '全量校验会重新读取曲库中所有音频文件的元数据并补全缺失的哈希/封面/歌词（保留手工锁定的标题、艺术家和专辑）。大曲库可能需要数分钟，是否继续？',
      '确认全量校验扫描',
      { type: 'info', confirmButtonText: '开始全量校验', cancelButtonText: '取消' }
    )
  } catch {
    return
  }
  if (!busy.value) await sync(false, false, true)
}

async function confirmOverwrite() {
  try {
    await ElMessageBox.confirm(
      '重新读取全部文件标签与内嵌/目录封面，覆盖手工编辑的标题、艺术家、专辑和手工上传的封面，并解除手工锁定。',
      '确认覆盖手工元数据',
      { type: 'warning', confirmButtonText: '确认执行', cancelButtonText: '取消' }
    )
  } catch {
    return
  }
  if (!busy.value) await sync(true)
}

async function confirmMissing() {
  const run = status.value?.latestRun
  const count = run?.pendingMissingTracks ?? 0
  const paths = run?.pendingMissingPaths?.slice(0, 5) ?? []
  try {
    await ElMessageBox.confirm(
      h('div', [
        h('p', count > 0
          ? `上次扫描时有 ${count} 首曲目找不到文件${paths.length ? '，例如：' : '。'}`
          : '上次扫描时有大量曲目找不到文件。'),
        h('ul', { style: 'margin: 8px 0; padding-left: 18px; overflow-wrap: anywhere' },
          paths.map((path) => h('li', { key: path }, path))),
        h('p', sourceState.value === 'empty'
          ? '音乐目录当前是空的。如果硬盘只是未连接，请取消并重新连接硬盘。'
          : '请先确认硬盘已连接且这些文件确实已移除。'),
        h('p', '继续后会重新扫描，并把仍然找不到的曲目标记为缺失。收藏和播放列表会保留，直到您清理缺失曲目。')
      ]),
      '确认标记缺失曲目',
      { type: 'warning', confirmButtonText: '重新扫描并标记', cancelButtonText: '取消' }
    )
  } catch {
    return
  }
  if (!busy.value) await sync(false, true)
}

async function trackRun(id: string) {
  const existing = runs.value.find((item) => item.id === id)
  if (existing) {
    trackedRun.value = existing
    skipNextQueryWatch = true
    await router.replace({ query: { ...route.query, run: id } })
    return
  }
  await router.replace({ query: { ...route.query, run: id } })
}

async function sync(overwriteMetadata: boolean, confirmMissing = false, fullRescan = overwriteMetadata) {
  requesting.value = true
  try {
    const result = await api.post<SyncRun>('/api/admin/library/sync', { fullRescan, overwriteMetadata, confirmMissing })
    page.value = 1
    fastPollUntil = Date.now() + 15000
    trackedRun.value = result.data
    skipNextQueryWatch = true
    await router.replace({ query: { ...route.query, run: result.data.id } })
    ElMessage.success('已提交同步任务')
    if (!disposed) await load(1, { silent: true })
  } catch (err) {
    error.value = getApiErrorMessage(err, '无法启动曲库同步')
    if (isAxiosError(err) && err.response?.status === 409 && !disposed) {
      await load(page.value, { silent: true })
    }
  } finally {
    requesting.value = false
  }
}

watch(trackedRunId, (nextId) => {
  if (disposed) return
  if (skipNextQueryWatch) {
    skipNextQueryWatch = false
    return
  }
  if (!nextId) {
    trackedRun.value = undefined
    return
  }
  trackedRun.value = undefined
  void load(page.value, { silent: true })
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

.missing-inline-link {
  padding: 0;
  height: auto;
  vertical-align: baseline;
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

.tracked-run-card__duration {
  margin-left: 8px;
  color: var(--text-secondary);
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

.tracked-run-card__attention {
  margin: 0;
  color: var(--el-color-warning);
  font-size: 13px;
}

.ignored-attention {
  color: var(--el-color-warning);
  font-weight: 600;
}

.failure-expand {
  padding: 8px 16px;
}
</style>
