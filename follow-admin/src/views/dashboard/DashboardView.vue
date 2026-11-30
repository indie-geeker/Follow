<template>
  <div class="dashboard">
    <section class="dashboard-heading">
      <div>
        <p class="eyebrow">你的音乐，由你整理</p>
        <h1>让好音乐，随时就绪。</h1>
        <p>从导入到复核，在这里继续今天的整理。</p>
      </div>
      <el-button type="primary" @click="router.push({ name: 'MusicImportCreate' })"
        ><el-icon><Plus /></el-icon>创建导入任务</el-button
      >
    </section>

    <div v-if="statsError" class="dashboard-notice" role="alert">
      <span>{{ statsError }}</span
      ><el-button text @click="loadStats">重试</el-button>
    </div>
    <section class="stats-grid" aria-label="音乐库概况" :aria-busy="statsLoading">
      <button
        v-for="stat in statCards"
        :key="stat.key"
        class="stat-card"
        @click="router.push(stat.path)"
      >
        <span class="stat-icon" :class="stat.key"
          ><el-icon><component :is="stat.icon" /></el-icon
        ></span>
        <span class="stat-info"
          ><strong>{{
            statsLoading ? '…' : stats ? stats[stat.key]?.toLocaleString('zh-CN') : '—'
          }}</strong
          ><span>{{ stat.label }}</span></span
        >
        <el-icon class="stat-arrow"><ArrowRight /></el-icon>
      </button>
    </section>

    <section class="tasks-panel glass-workspace">
      <div class="panel-heading">
        <div>
          <h2>待办与导入</h2>
          <p>复核后再入库，每一步都有记录。</p>
        </div>
        <el-button text :loading="tasksLoading" @click="loadTasks">刷新</el-button>
      </div>
      <div v-if="tasksError" class="dashboard-notice" role="alert">
        <span>{{ tasksError }}</span
        ><el-button @click="loadTasks">重新加载</el-button>
      </div>
      <div v-else class="task-shortcuts" :aria-busy="tasksLoading">
        <button
          v-for="task in taskCards"
          :key="task.status"
          class="task-shortcut"
          @click="openTaskList(task.status)"
        >
          <span>{{ task.label }}</span
          ><strong>{{ tasksLoading ? '…' : (taskCounts[task.status] ?? '—') }}</strong
          ><span class="task-hint"
            >{{ task.hint }} <el-icon><ArrowRight /></el-icon
          ></span>
        </button>
      </div>
    </section>

    <section class="glass-workspace recent-panel">
      <div class="panel-heading">
        <div>
          <h2>最近导入</h2>
          <p>查看进度，继续尚未完成的任务。</p>
        </div>
        <el-button text @click="openTaskList()"
          >查看全部 <el-icon><ArrowRight /></el-icon
        ></el-button>
      </div>
      <p v-if="tasksLoading" class="dashboard-empty" role="status">正在读取导入记录…</p>
      <p v-else-if="tasksError" class="dashboard-empty">记录暂时不可用，请重试加载。</p>
      <p v-else-if="recentBatches.length === 0" class="dashboard-empty">
        还没有导入记录，创建第一个任务开始整理音乐。
      </p>
      <div v-else class="recent-list">
        <button
          v-for="batch in recentBatches"
          :key="batch.id"
          class="recent-task"
          @click="router.push({ name: 'MusicImportDetail', params: { jobId: batch.id } })"
        >
          <span class="task-art"
            ><el-icon><FolderOpened /></el-icon
          ></span>
          <span class="recent-copy"
            ><strong :title="batch.sourceKind === 'browserStaging' ? '浏览器上传' : batch.relativeDirectory || '音乐库根目录'">{{
              batch.sourceKind === 'browserStaging'
                ? '浏览器上传'
                : batch.relativeDirectory || '音乐库根目录'
            }}</strong
            ><span :title="`${formatDate(batch.createdAt)} · ${batch.discoveredFileCount} 个文件`"
              >{{ formatDate(batch.createdAt) }} · {{ batch.discoveredFileCount }} 个文件</span
            ></span
          >
          <el-tag :type="musicImportBatchStatusTones[batch.status]">{{
            musicImportBatchStatusLabels[batch.status]
          }}</el-tag>
          <el-icon class="recent-arrow"><ArrowRight /></el-icon>
        </button>
      </div>
    </section>
  </div>
</template>
<script setup lang="ts">
import { ref, onMounted, onBeforeUnmount } from 'vue'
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
import { musicImportBatchStatusLabels, musicImportBatchStatusTones } from '@/types/musicImport'
import type { MusicImportBatchStatus, MusicImportBatchSummary } from '@/types/musicImport'

const router = useRouter()
const statCards = [
  { key: 'totalTracks', label: '曲目', icon: Headset, path: '/tracks' },
  { key: 'totalArtists', label: '艺术家', icon: UserFilled, path: '/artists' },
  { key: 'totalAlbums', label: '专辑', icon: Collection, path: '/albums' },
  { key: 'totalUsers', label: '家庭成员', icon: User, path: '/users' }
]
const taskCards = [
  { status: 'awaitingReview', label: '等待人工复核', hint: '选择要保留的音乐' },
  { status: 'readyToApply', label: '等待应用决定', hint: '确认后完成入库' },
  { status: 'failed', label: '任务失败', hint: '查看原因与详情' },
  { status: 'completedWithErrors', label: '完成但有错误', hint: '检查未完成的文件' }
] satisfies { status: MusicImportBatchStatus; label: string; hint: string }[]
const stats = ref<Record<string, number> | null>(null)
const statsLoading = ref(true)
const statsError = ref('')
const tasksLoading = ref(true)
const tasksError = ref('')
const taskCounts = ref<Partial<Record<MusicImportBatchStatus, number>>>({})
const recentBatches = ref<MusicImportBatchSummary[]>([])
const taskGate = createLatestRequestGate()
const statGate = createLatestRequestGate()
async function loadStats() {
  const token = statGate.begin()
  statsLoading.value = true
  statsError.value = ''
  try {
    const response = await api.get('/api/admin/dashboard')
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
  const token = taskGate.begin()
  tasksLoading.value = true
  tasksError.value = ''
  try {
    const [recent, ...counts] = await Promise.all([
      musicImports.listBatches({ page: 1, pageSize: 5 }),
      ...taskCards.map((task) =>
        musicImports.listBatches({ page: 1, pageSize: 1, status: task.status })
      )
    ])
    if (!taskGate.isLatest(token)) return
    recentBatches.value = recent.batches
    taskCounts.value = Object.fromEntries(
      taskCards.map((task, i) => [task.status, counts[i]!.totalCount])
    )
  } catch {
    if (taskGate.isLatest(token)) tasksError.value = '导入任务加载失败，请稍后重试。'
  } finally {
    if (taskGate.isLatest(token)) tasksLoading.value = false
  }
}
function openTaskList(status?: MusicImportBatchStatus) {
  void router.push({ name: 'MusicImports', query: status ? { status } : {} })
}
function formatDate(value: string) {
  return new Intl.DateTimeFormat('zh-CN', {
    month: 'short',
    day: 'numeric',
    hour: '2-digit',
    minute: '2-digit'
  }).format(new Date(value))
}
onMounted(() => {
  void loadStats()
  void loadTasks()
})
onBeforeUnmount(() => {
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
  color: #f7f5ff;
}
.dashboard-heading,
.stats-grid,
.dashboard > .dashboard-notice {
  flex-shrink: 0;
}
.dashboard-heading {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
}
.eyebrow {
  color: #c6bbff;
  font-size: 12px;
  margin-bottom: 6px;
  letter-spacing: 0.1em;
}
h1 {
  font-size: clamp(22px, 2.4vw, 30px);
  font-weight: 650;
  margin: 0 0 6px;
  letter-spacing: -0.025em;
}
.dashboard-heading p:not(.eyebrow),
.panel-heading p {
  color: #c8c7dc;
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
  background: rgba(255, 255, 255, 0.09);
  backdrop-filter: blur(20px);
  border: 1px solid rgba(255, 255, 255, 0.17);
  border-radius: 18px;
  padding: 16px;
  display: flex;
  align-items: center;
  gap: 12px;
  text-align: left;
  color: #fff;
  cursor: pointer;
  box-shadow: 0 8px 32px rgba(0, 0, 0, 0.15);
  transition:
    background 0.2s,
    transform 0.2s;
  min-width: 0;
  font: inherit;
}
.stat-card:hover {
  background: rgba(255, 255, 255, 0.14);
  transform: translateY(-3px);
}
.stat-card:focus-visible,
.task-shortcut:focus-visible,
.recent-task:focus-visible {
  outline: 2px solid #d0c8ff;
  outline-offset: 3px;
}
.stat-icon {
  width: 48px;
  height: 48px;
  border-radius: 14px;
  display: grid;
  place-items: center;
  font-size: 23px;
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
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.stat-info > span {
  font-size: 13px;
  color: #d4d0e1;
}
.stat-arrow {
  margin-left: auto;
  opacity: 0.65;
}
.glass-workspace {
  display: flex;
  flex-direction: column;
  min-height: 0;
  background: rgba(24, 29, 53, 0.6);
  border: 1px solid rgba(255, 255, 255, 0.17);
  border-radius: 20px;
  backdrop-filter: blur(24px);
  box-shadow: 0 12px 36px rgba(0, 0, 0, 0.14);
  overflow: hidden;
}
.tasks-panel { flex: 1; }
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
  padding: 10px;
  text-align: left;
  border-radius: 14px;
  border: 1px solid rgba(255, 255, 255, 0.12);
  background: linear-gradient(140deg, rgba(146, 124, 248, 0.16), rgba(255, 255, 255, 0.035));
  color: #e9e4f9;
  cursor: pointer;
  font: inherit;
  font-size: 13px;
}
.task-shortcut:hover {
  background: rgba(166, 147, 255, 0.18);
  border-color: #a99cf0;
}
.task-shortcut strong {
  font-size: 26px;
  line-height: 1.2;
  font-variant-numeric: tabular-nums;
}
.task-hint {
  color: #c2bfd6;
  font-size: 12px;
}
.recent-task {
  display: flex;
  align-items: center;
  gap: 16px;
  width: 100%;
  padding: 12px 20px;
  border: 0;
  border-top: 1px solid rgba(255, 255, 255, 0.09);
  background: transparent;
  color: inherit;
  text-align: left;
  font: inherit;
  cursor: pointer;
}
.recent-task:hover {
  background: rgba(255, 255, 255, 0.06);
}
.task-art {
  display: grid;
  place-items: center;
  width: 44px;
  height: 44px;
  border-radius: 12px;
  flex-shrink: 0;
  background: rgba(179, 155, 255, 0.16);
  color: #d6c8ff;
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
  overflow-wrap: anywhere;
}
.recent-copy > span {
  color: #c8c4d9;
  font-size: 12px;
}
.dashboard-empty {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 20px 24px 32px;
  color: #c8c4d9;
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
  padding: 16px 24px;
  color: #ffd0d8;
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
    grid-template-rows: auto auto auto minmax(0, 1fr);
    grid-template-areas: 'heading heading' 'notice notice' 'stats stats' 'tasks recent';
  }
  .dashboard-heading { grid-area: heading; }
  .dashboard > .dashboard-notice { grid-area: notice; }
  .stats-grid { grid-area: stats; }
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
