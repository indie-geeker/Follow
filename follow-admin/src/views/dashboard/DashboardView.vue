<template>
  <div class="dashboard">
    <section class="dashboard-heading">
      <div>
        <p class="eyebrow">你的音乐，由你整理</p>
        <h1>让好音乐，随时就绪。</h1>
        <p>{{ capabilities.direct ? '查看直读目录和同步状态。' : '上传与扫描的文件将先分析，再进入复核。' }}</p>
      </div>
      <el-button v-if="managed && (capabilities.canUpload || capabilities.canScanImport)" type="primary" @click="router.push({ name: capabilities.canScanImport ? 'MusicImportCreate' : 'MusicImportFolderUpload' })">
        <el-icon><Plus /></el-icon>创建导入任务
      </el-button>
    </section>

    <div v-if="!capabilities.loaded" class="inline-notice inline-notice--danger" role="alert">
      <span>无法读取曲库模式。</span>
      <el-button text @click="capabilities.load()">重试</el-button>
    </div>

    <div v-if="statsError" class="inline-notice inline-notice--danger" role="alert">
      <span>{{ statsError }}</span>
      <el-button text @click="loadStats">重试</el-button>
    </div>

    <section class="stats-grid" aria-label="音乐库概况" :aria-busy="statsLoading">
      <button
        v-for="stat in statCards"
        :key="stat.key"
        type="button"
        class="stat-card"
        @click="router.push(stat.path)"
      >
        <span class="stat-icon" :class="stat.key">
          <el-icon><component :is="stat.icon" /></el-icon>
        </span>
        <span class="stat-info">
          <strong>{{
            statsLoading ? '…' : stats ? stats[stat.key]?.toLocaleString('zh-CN') : '—'
          }}</strong>
          <span>{{ stat.label }}</span>
        </span>
        <el-icon class="stat-arrow"><ArrowRight /></el-icon>
      </button>
    </section>

    <section v-if="capabilities.direct" class="glass-workspace tasks-panel direct-sync-panel">
      <div class="panel-heading">
        <div>
          <h2>{{ syncStatus?.sourceAlias ?? capabilities.directLibraryAlias ?? '直读目录' }}</h2>
        </div>
        <div class="direct-sync-actions">
          <el-button
            type="primary"
            :loading="syncing"
            :disabled="!syncStatus || sourceState === 'unavailable' || syncStatus.isRunning || syncStatus.latestRun?.status === 'queued' || syncing"
            @click="sync"
          >
            增量同步
          </el-button>
          <el-button @click="router.push({ name: 'LibrarySync' })">查看同步记录</el-button>
        </div>
      </div>

      <div v-if="syncStatus" class="direct-sync-body">
        <div class="direct-sync-metrics">
          <el-tag :type="syncStatus.sourceAvailable ? 'success' : 'danger'" size="small">
            {{ sourceStateLabels[sourceState] }}
          </el-tag>
          <span>
            共索引 {{ syncStatus.totalDirectTracks.toLocaleString('zh-CN') }} 首
            （正常 {{ Math.max(0, syncStatus.totalDirectTracks - syncStatus.missingTracks).toLocaleString('zh-CN') }} 首
            <template v-if="syncStatus.missingTracks > 0">
              ·
              <el-button
                link
                type="warning"
                class="missing-count-link"
                @click="router.push({ name: 'Tracks', query: { missing: 'only' } })"
              >
                缺失 {{ syncStatus.missingTracks.toLocaleString('zh-CN') }} 首
              </el-button>
            </template>
            <template v-else>· 缺失 0 首</template>）
          </span>
        </div>
        <p class="direct-sync-run-meta">
          <template v-if="syncStatus.latestRun">
            最近同步：{{ formatDateTime(syncStatus.latestRun.createdAt, 'medium') }}
            · {{ syncLabels[syncStatus.latestRun.status] ?? syncStatus.latestRun.status }}
          </template>
          <template v-else>暂无同步记录</template>
        </p>
      </div>

      <div
        v-if="syncStatus && !syncStatus.sourceAvailable"
        class="dashboard-notice"
        role="alert"
      >
        <span>{{ sourceState === 'empty'
          ? '音乐目录是空的，外置硬盘可能未连接。曲目不会被标记为缺失，重新连接后即可恢复播放。'
          : '直读音乐目录当前不可访问，请检查宿主机挂载路径或外置硬盘连接状态。' }}</span>
        <el-button link type="danger" @click="loadSync">重新检查</el-button>
      </div>
      <div
        v-else-if="syncStatus?.latestRun?.missingCircuitBreakerTripped"
        class="dashboard-notice dashboard-notice--warning"
        role="alert"
      >
        <span>最近一次同步触发了大规模缺失保护熔断，请前往同步记录核对目录后确认。</span>
        <el-button link type="warning" @click="router.push({ name: 'LibrarySync' })">前往处理</el-button>
      </div>
      <div
        v-else-if="syncStatus?.latestRun?.errorSummary"
        class="dashboard-notice"
        role="alert"
      >
        <span>{{ syncStatus.latestRun.errorSummary }}</span>
        <el-button link type="danger" @click="router.push({ name: 'LibrarySync' })">查看详情</el-button>
      </div>
      <p v-if="syncError" class="dashboard-notice" role="alert">
        <span>{{ syncError }}</span>
        <el-button link @click="loadSync">重试</el-button>
      </p>
    </section>

    <section v-if="managed && stats?.totalTracks === 0" class="first-music-panel glass-workspace">
      <div class="panel-heading">
        <div>
          <h2>添加第一批音乐</h2>
          <p>分析后可复核候选曲目和重复文件。</p>
        </div>
        <div class="first-music-actions">
          <el-button v-if="capabilities.canUpload" @click="router.push({ name: 'Tracks', hash: '#single-track-upload' })">上传单曲</el-button>
          <el-button v-if="capabilities.canUpload" @click="router.push({ name: 'MusicImportFolderUpload' })">上传电脑文件夹</el-button>
          <el-button v-if="capabilities.canScanImport" @click="router.push({ name: 'MusicImportCreate' })">扫描服务器目录</el-button>
        </div>
      </div>
    </section>

    <section v-if="managed" class="tasks-panel glass-workspace">
      <div class="panel-heading">
        <div>
          <h2>待办与导入</h2>
          <p>复核后再入库，每一步都有记录。</p>
        </div>
        <el-button text :loading="tasksLoading" @click="loadTasks">刷新</el-button>
      </div>
      <div v-if="tasksError" class="dashboard-notice" role="alert">
        <span>{{ tasksError }}</span>
        <el-button @click="loadTasks">重新加载</el-button>
      </div>
      <template v-else>
        <div v-if="tasksPartialError" class="dashboard-notice dashboard-notice--warning" role="status">
          <span>{{ tasksPartialError }}</span>
          <el-button link @click="loadTasks">重试</el-button>
        </div>
        <div class="task-shortcuts" :aria-busy="tasksLoading">
          <button
            v-for="task in taskCards"
            :key="task.status"
            type="button"
            class="task-shortcut"
            @click="openTaskList(task.status)"
          >
            <span>{{ task.label }}</span>
            <strong>{{ tasksLoading ? '…' : (taskCounts[task.status] ?? '—') }}</strong>
            <span class="task-hint">
              {{ task.hint }} <el-icon><ArrowRight /></el-icon>
            </span>
          </button>
        </div>
      </template>
    </section>

    <section v-if="managed" class="glass-workspace recent-panel">
      <div class="panel-heading">
        <div>
          <h2>最近导入</h2>
          <p>查看进度，继续尚未完成的任务。</p>
        </div>
        <el-button text @click="openTaskList()">
          查看全部 <el-icon><ArrowRight /></el-icon>
        </el-button>
      </div>
      <p v-if="tasksLoading" class="dashboard-empty" role="status">正在读取导入记录…</p>
      <p v-else-if="tasksError || recentFailed" class="dashboard-empty">记录暂时不可用，请重试加载。</p>
      <p v-else-if="recentBatches.length === 0" class="dashboard-empty">
        还没有导入记录，创建第一个任务开始整理音乐。
      </p>
      <div v-else class="recent-list">
        <button
          v-for="batch in recentBatches"
          :key="batch.id"
          type="button"
          class="recent-task"
          @click="router.push({ name: 'MusicImportDetail', params: { jobId: batch.id } })"
        >
          <span class="task-art">
            <el-icon><FolderOpened /></el-icon>
          </span>
          <span class="recent-copy">
            <strong :title="batch.sourceKind === 'browserStaging' ? '浏览器上传' : batch.relativeDirectory || '音乐库根目录'">{{
              batch.sourceKind === 'browserStaging'
                ? '浏览器上传'
                : batch.relativeDirectory || '音乐库根目录'
            }}</strong>
            <span :title="`${formatDateTime(batch.createdAt, 'medium')} · ${batch.discoveredFileCount} 个文件`">
              {{ formatDateTime(batch.createdAt, 'medium') }} · {{ batch.discoveredFileCount }} 个文件
            </span>
          </span>
          <el-tag :type="musicImportBatchStatusTones[batch.status]">
            {{ musicImportBatchStatusLabels[batch.status] }}
          </el-tag>
          <el-icon class="recent-arrow"><ArrowRight /></el-icon>
        </button>
      </div>
    </section>
  </div>
</template>

<script setup lang="ts">
import { computed, ref, watch, onMounted, onBeforeUnmount } from 'vue'
import { isAxiosError } from 'axios'
import { ElMessage } from 'element-plus'
import { useCapabilitiesStore } from '@/stores/capabilities'
import { getApiErrorMessage } from '@/utils/apiError'
import { useRouter } from 'vue-router'
import {
  User,
  Headset,
  UserFilled,
  Collection,
  Plus,
  ArrowRight,
  FolderOpened
} from '@element-plus/icons-vue'
import api from '@/api'
import musicImports from '@/api/musicImports'
import { createLatestRequestGate } from '@/utils/latestRequest'
import { formatDateTime } from '@/utils/formatters'
import { musicImportBatchStatusLabels, musicImportBatchStatusTones } from '@/types/musicImport'
import type { MusicImportBatchStatus, MusicImportBatchSummary } from '@/types/musicImport'
import type { DashboardStats } from '@/types/music'
import { sourceStateLabels, sourceStateOf } from '@/utils/librarySync'

const router = useRouter()
const capabilities = useCapabilitiesStore()
const managed = computed(() => capabilities.loaded && !capabilities.direct)
const syncStatus = ref<{
  sourceAlias: string
  sourceAvailable: boolean
  sourceState?: string
  totalDirectTracks: number
  missingTracks: number
  isRunning: boolean
  latestRun?: {
    id?: string
    createdAt: string
    status: string
    errorSummary?: string | null
    missingCircuitBreakerTripped?: boolean
  }
}>()
const sourceState = computed(() => sourceStateOf(syncStatus.value))
const syncLabels: Record<string, string> = {
  queued: '等待中', running: '扫描中', completed: '已完成', failed: '失败', cancelled: '已取消'
}
const syncError = ref('')
const syncing = ref(false)
let syncTimer: number | undefined
let syncFastUntil = 0
let disposed = false

function clearSyncTimer() {
  if (syncTimer !== undefined) {
    window.clearTimeout(syncTimer)
    syncTimer = undefined
  }
}

function scheduleSyncPoll() {
  clearSyncTimer()
  if (disposed || document.hidden || !capabilities.direct) return
  const isActive = Boolean(
    syncStatus.value?.isRunning ||
    syncStatus.value?.latestRun?.status === 'queued' ||
    syncStatus.value?.latestRun?.status === 'running'
  )
  const interval = isActive || Date.now() < syncFastUntil ? 5000 : 30000
  syncTimer = window.setTimeout(() => {
    syncTimer = undefined
    if (!disposed && !document.hidden && capabilities.direct) void loadSync()
  }, interval)
}

function handleVisibilityChange() {
  if (document.hidden) clearSyncTimer()
  else if (capabilities.direct) void loadSync()
}

const syncRequestGate = createLatestRequestGate()

async function loadSync() {
  clearSyncTimer()
  const token = syncRequestGate.begin()
  const prevActive = Boolean(
    syncStatus.value?.isRunning ||
    syncStatus.value?.latestRun?.status === 'queued' ||
    syncStatus.value?.latestRun?.status === 'running'
  )
  const prevRunId = syncStatus.value?.latestRun?.id
  try {
    const response = await api.get('/api/admin/library/sync/status')
    if (disposed || !syncRequestGate.isLatest(token)) return
    syncStatus.value = response.data
    syncError.value = ''
    const nextRun = syncStatus.value?.latestRun
    const nowCompleted = nextRun?.status === 'completed' && !syncStatus.value?.isRunning
    if (nowCompleted && (prevActive || (prevRunId && nextRun?.id && nextRun.id !== prevRunId))) {
      void loadStats()
    }
  } catch (error) {
    if (!disposed && syncRequestGate.isLatest(token)) {
      syncError.value = getApiErrorMessage(error, '无法读取同步状态')
    }
  } finally {
    if (syncRequestGate.isLatest(token)) scheduleSyncPoll()
  }
}

async function sync() {
  if (syncing.value) return
  syncing.value = true
  try {
    await api.post('/api/admin/library/sync', { fullRescan: false })
    ElMessage.success('已提交增量同步任务')
    syncFastUntil = Date.now() + 15000
    await loadSync()
  } catch (error) {
    syncError.value = getApiErrorMessage(error, '无法启动同步')
    if (isAxiosError(error) && error.response?.status === 409) {
      await loadSync()
    }
  } finally {
    syncing.value = false
  }
}

const statCards = [
  { key: 'totalTracks', label: '曲目', icon: Headset, path: '/tracks' },
  { key: 'totalArtists', label: '艺术家', icon: UserFilled, path: '/artists' },
  { key: 'totalAlbums', label: '专辑', icon: Collection, path: '/albums' },
  { key: 'totalUsers', label: '家庭成员', icon: User, path: '/users' }
] as const

const taskCards = [
  { status: 'awaitingReview', label: '等待人工复核', hint: '选择要保留的音乐' },
  { status: 'readyToApply', label: '等待应用决定', hint: '确认后完成入库' },
  { status: 'failed', label: '任务失败', hint: '查看原因与详情' },
  { status: 'completedWithErrors', label: '完成但有错误', hint: '检查未完成的文件' }
] satisfies { status: MusicImportBatchStatus; label: string; hint: string }[]

const stats = ref<DashboardStats | null>(null)
const statsLoading = ref(true)
const statsError = ref('')
const tasksLoading = ref(true)
const tasksError = ref('')
const tasksPartialError = ref('')
const recentFailed = ref(false)
const taskCounts = ref<Partial<Record<MusicImportBatchStatus, number>>>({})
const recentBatches = ref<MusicImportBatchSummary[]>([])
const taskGate = createLatestRequestGate()
const statGate = createLatestRequestGate()

async function loadStats() {
  const token = statGate.begin()
  statsLoading.value = true
  statsError.value = ''
  try {
    const response = await api.get<DashboardStats>('/api/admin/dashboard')
    if (statGate.isLatest(token)) stats.value = response.data
  } catch {
    if (statGate.isLatest(token)) {
      stats.value = null
      statsError.value = '音乐库概况加载失败。'
    }
  } finally {
    if (statGate.isLatest(token)) statsLoading.value = false
  }
}

async function loadTasks() {
  if (!managed.value) return
  const token = taskGate.begin()
  tasksLoading.value = true
  tasksError.value = ''
  tasksPartialError.value = ''
  recentFailed.value = false

  try {
    const [recentResult, ...countResults] = await Promise.allSettled([
      musicImports.listBatches({ page: 1, pageSize: 5 }),
      ...taskCards.map((task) =>
        musicImports.listBatches({ page: 1, pageSize: 1, status: task.status })
      )
    ])

    if (!taskGate.isLatest(token)) return

    let rejectedCount = 0

    if (recentResult.status === 'fulfilled') {
      recentBatches.value = recentResult.value.batches
    } else {
      recentBatches.value = []
      recentFailed.value = true
      rejectedCount += 1
    }

    const nextCounts: Partial<Record<MusicImportBatchStatus, number>> = {}
    countResults.forEach((result, index) => {
      const card = taskCards[index]
      if (!card) return
      if (result.status === 'fulfilled') {
        nextCounts[card.status] = result.value.totalCount
      } else {
        rejectedCount += 1
      }
    })
    taskCounts.value = nextCounts

    const totalRequests = 1 + taskCards.length
    if (rejectedCount === totalRequests) {
      tasksError.value = '导入任务加载失败，请稍后重试。'
    } else if (rejectedCount > 0) {
      tasksPartialError.value = '部分导入统计暂时不可用，其余数据已正常显示。'
    }
  } finally {
    if (taskGate.isLatest(token)) tasksLoading.value = false
  }
}

function openTaskList(status?: MusicImportBatchStatus) {
  void router.push({ name: 'MusicImports', query: status ? { status } : {} })
}

onMounted(() => {
  document.addEventListener('visibilitychange', handleVisibilityChange)
  void loadStats()
})
watch(() => capabilities.direct, (direct) => {
  clearSyncTimer()
  if (direct) {
    void loadSync()
  }
}, { immediate: true })
watch(managed, (active) => { if (active) void loadTasks() }, { immediate: true })

onBeforeUnmount(() => {
  disposed = true
  clearSyncTimer()
  document.removeEventListener('visibilitychange', handleVisibilityChange)
  taskGate.invalidate()
  statGate.invalidate()
})
</script>

<style scoped>
.dashboard {
  display: flex;
  flex-direction: column;
  height: 100%;
  min-height: 0;
  gap: 16px;
  max-width: 1500px;
  margin: 0 auto;
  color: var(--text-primary);
}
.dashboard-heading,
.stats-grid,
.first-music-panel,
.dashboard > .inline-notice {
  flex-shrink: 0;
}
.dashboard-heading {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
}
.eyebrow {
  color: var(--text-eyebrow);
  font-size: 12px;
  margin-bottom: 6px;
  letter-spacing: 0.1em;
}
h1 {
  font-size: clamp(22px, 2.4vw, 30px);
  font-weight: 650;
  margin: 0 0 6px;
  color: var(--text-primary);
  letter-spacing: -0.025em;
}
.dashboard-heading p:not(.eyebrow),
.panel-heading p {
  color: var(--text-secondary);
  font-size: 14px;
  line-height: 1.6;
}
.stats-grid {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 12px;
}
.stat-card {
  position: relative;
  background: var(--bg-card);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
  border: 1px solid var(--border-color);
  border-radius: 18px;
  padding: 16px;
  display: flex;
  align-items: center;
  gap: 12px;
  text-align: left;
  color: var(--text-primary);
  cursor: pointer;
  box-shadow: var(--shadow-card);
  transition:
    background-color var(--transition-fast),
    border-color var(--transition-fast),
    transform var(--transition-fast);
  min-width: 0;
  font: inherit;
}
.stat-card:hover {
  background: var(--bg-surface-hover);
  border-color: var(--border-strong);
  transform: translateY(-2px);
}
.stat-card:focus-visible,
.task-shortcut:focus-visible,
.recent-task:focus-visible {
  outline: 2px solid var(--focus-ring);
  outline-offset: 3px;
}
.stat-icon {
  width: 48px;
  height: 48px;
  border-radius: 14px;
  display: grid;
  place-items: center;
  font-size: 23px;
  color: #ffffff;
  flex-shrink: 0;
}
.totalTracks {
  background: var(--gradient-tracks);
}
.totalArtists {
  background: var(--gradient-artists);
}
.totalAlbums {
  background: var(--gradient-albums);
}
.totalUsers {
  background: var(--gradient-users);
}
.stat-info {
  display: grid;
  min-width: 0;
  gap: 4px;
}
.stat-info strong {
  font-size: clamp(20px, 1.8vw, 26px);
  line-height: 1.2;
  color: var(--text-primary);
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.stat-info > span {
  font-size: 13px;
  color: var(--text-secondary);
}
.stat-arrow {
  margin-left: auto;
  color: var(--text-muted);
}
.glass-workspace {
  display: flex;
  flex-direction: column;
  min-height: 0;
  background: var(--bg-card);
  border: 1px solid var(--border-color);
  border-radius: 20px;
  backdrop-filter: blur(24px);
  -webkit-backdrop-filter: blur(24px);
  box-shadow: var(--shadow-card);
  overflow: hidden;
}
.tasks-panel { flex: 1; }
.tasks-panel.direct-sync-panel { flex: 0 0 auto; }
.first-music-actions,
.direct-sync-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}
.first-music-actions .el-button,
.direct-sync-actions .el-button {
  margin-left: 0;
}
.direct-sync-body {
  display: grid;
  gap: 8px;
  padding: 0 20px 16px;
  font-size: 14px;
  color: var(--text-secondary);
}
.direct-sync-metrics {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px;
}
.missing-count-link {
  padding: 0;
  height: auto;
  vertical-align: baseline;
}
.direct-sync-run-meta {
  margin: 0;
  font-size: 13px;
  color: var(--text-muted);
}
.recent-panel { flex: 1.15; }
.panel-heading {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-shrink: 0;
  padding: 14px 20px;
}
h2 {
  font-size: 18px;
  font-weight: 650;
  color: var(--text-primary);
  margin: 0 0 4px;
}
.task-shortcuts {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  align-content: start;
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  overscroll-behavior-y: contain;
  gap: 10px;
  padding: 0 20px 12px;
}
.task-shortcut {
  display: grid;
  gap: 6px;
  padding: 12px;
  text-align: left;
  border-radius: 14px;
  border: 1px solid var(--border-color);
  background: var(--bg-accent-subtle);
  color: var(--text-primary);
  cursor: pointer;
  font: inherit;
  font-size: 13px;
  transition:
    background-color var(--transition-fast),
    border-color var(--transition-fast);
}
.task-shortcut:hover {
  background: var(--bg-accent-hover);
  border-color: var(--border-accent);
}
.task-shortcut strong {
  font-size: 26px;
  line-height: 1.2;
  color: var(--text-primary);
  font-variant-numeric: tabular-nums;
}
.task-hint {
  color: var(--text-secondary);
  font-size: 12px;
  display: inline-flex;
  align-items: center;
  gap: 4px;
}
.recent-task {
  display: flex;
  align-items: center;
  gap: 16px;
  width: 100%;
  padding: 12px 20px;
  border: 0;
  border-top: 1px solid var(--border-subtle);
  background: transparent;
  color: inherit;
  text-align: left;
  font: inherit;
  cursor: pointer;
  transition: background-color var(--transition-fast);
}
.recent-task:hover {
  background: var(--bg-surface-hover);
}
.task-art {
  display: grid;
  place-items: center;
  width: 44px;
  height: 44px;
  border-radius: 12px;
  flex-shrink: 0;
  background: var(--bg-accent-subtle);
  color: var(--text-accent);
  font-size: 22px;
}
.recent-copy {
  display: grid;
  gap: 5px;
  flex: 1;
  min-width: 0;
}
.recent-copy strong {
  font-size: 14px;
  font-weight: 550;
  color: var(--text-primary);
  overflow-wrap: anywhere;
}
.recent-copy > span {
  color: var(--text-secondary);
  font-size: 12px;
}
.recent-arrow {
  color: var(--text-muted);
}
.dashboard-empty {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 20px 24px 32px;
  color: var(--text-secondary);
  line-height: 1.7;
}
.tasks-panel > .dashboard-notice {
  min-height: 0;
  overflow-y: auto;
}
.dashboard-notice {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 20px;
  color: var(--text-danger);
  background: var(--bg-notice-danger);
  border-top: 1px solid var(--border-notice-danger);
  font-size: 13px;
}
.dashboard-notice--warning {
  margin: 0 20px 10px;
  border: 1px solid var(--border-notice-warning);
  border-radius: var(--radius-sm);
  color: var(--text-warning);
  background: var(--bg-notice-warning);
}
@media (max-width: 1100px) {
  .stats-grid,
  .task-shortcuts {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}
@media (max-width: 600px) {
  .dashboard {
    gap: 12px;
  }
  .dashboard-heading {
    align-items: flex-start;
    flex-direction: column;
    gap: 8px;
  }
  .stats-grid {
    gap: 10px;
  }
  .stat-card {
    padding: 12px 10px;
    gap: 10px;
  }
  .stat-icon {
    width: 36px;
    height: 36px;
    border-radius: 10px;
    font-size: 19px;
  }
  .stat-arrow {
    display: none;
  }
  .stat-info strong {
    font-size: 22px;
  }
  .tasks-panel { flex: 1.1; }
  .recent-panel { flex: 1; }
  .panel-heading p { display: none; }
  .panel-heading {
    padding: 12px 14px;
    align-items: flex-start;
  }
  .first-music-panel .panel-heading { flex-direction: column; }
  .task-shortcuts {
    padding: 0 14px 12px;
    gap: 8px;
  }
  .task-shortcut {
    grid-template-columns: minmax(0, 1fr) auto;
    gap: 6px;
    padding: 10px;
  }
  .task-shortcut strong {
    grid-column: 2;
    grid-row: 1;
    font-size: 22px;
  }
  .task-hint {
    grid-column: 1 / -1;
    font-size: 11px;
    line-height: 1.4;
  }
}
@media (max-width: 600px), (max-height: 520px) {
  .recent-task {
    display: grid;
    grid-template-columns: 32px minmax(0, 1fr) auto;
    padding: 12px 14px;
    gap: 8px;
  }
  .task-art {
    grid-row: 1 / 3;
    width: 32px;
    height: 32px;
    font-size: 18px;
  }
  .recent-copy { grid-row: 1 / 3; }
  .recent-copy strong,
  .recent-copy > span {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .recent-task > .el-tag { grid-column: 3; }
  .recent-arrow { grid-column: 3; justify-self: end; margin-left: 0; }
}

@media (max-height: 800px) {
  .panel-heading p { display: none; }
}
@media (max-height: 700px) {
  .dashboard { gap: 10px; }
  .dashboard-heading .eyebrow,
  .dashboard-heading p:not(.eyebrow),
  .panel-heading p { display: none; }
  h1 { margin: 0; font-size: 22px; }
  .stats-grid { grid-template-columns: repeat(4, minmax(0, 1fr)); }
  .stat-card {
    padding: 10px;
    gap: 8px;
  }
  .stat-info strong { font-size: 22px; }
  .panel-heading { padding: 10px 14px; }
}
@media (max-height: 700px) and (max-width: 600px) {
  .stats-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .stat-icon { display: none; }
  .stat-info { display: flex; align-items: baseline; gap: 6px; }
  .stat-info strong { min-width: 0; font-size: 16px; }
  .stat-info > span { font-size: 11px; }
}
@media (max-height: 700px) and (max-width: 1100px) {
  .stat-icon,
  .stat-arrow { display: none; }
}
@media (max-height: 520px) and (min-width: 601px) {
  .dashboard {
    display: grid;
    grid-template-columns: minmax(0, 1fr) minmax(0, 1.15fr);
    grid-template-rows: auto auto auto auto minmax(0, 1fr);
    grid-template-areas: 'heading heading' 'notice notice' 'stats stats' 'first first' 'tasks recent';
  }
  .dashboard-heading { grid-area: heading; }
  .dashboard > .inline-notice { grid-area: notice; }
  .stats-grid { grid-area: stats; }
  .first-music-panel { grid-area: first; }
  .tasks-panel { grid-area: tasks; }
  .recent-panel { grid-area: recent; }
  .task-shortcut { grid-template-columns: minmax(0, 1fr) auto; }
  .task-shortcut strong { grid-column: 2; grid-row: 1; font-size: 22px; }
  .task-hint { grid-column: 1 / -1; }
}
.recent-list {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  overscroll-behavior-y: contain;
}
</style>
