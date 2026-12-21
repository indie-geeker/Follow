<template>
  <div class="review-page">
    <nav class="review-nav" aria-label="审核页面导航">
      <el-button link @click="router.push({ name: 'MusicImportDetail', params: { jobId: batchId } })">
        <el-icon><ArrowLeft /></el-icon>
        返回任务详情
      </el-button>
      <span>批次 {{ batchId.slice(0, 8).toUpperCase() }}</span>
    </nav>

    <section class="review-hero">
      <div>
        <span class="review-hero__eyebrow">人工复核工作台</span>
        <h1>重复曲目人工复核</h1>
        <p>疑似重复、音频换版和不同录音需要逐组复核。</p>
      </div>
      <div class="review-hero__actions">
        <el-button :loading="activeBulkAction === 'quickCreate'" :disabled="!canBulkDecide" @click="bulkDecide('createAllConflictFree', true, 'quickCreate')">
          一键导入无冲突新曲
        </el-button>
        <el-button :loading="activeBulkAction === 'confirmCreate'" :disabled="!canBulkDecide" @click="bulkDecide('createAllConflictFree', false, 'confirmCreate')">
          批量确认无冲突新曲
        </el-button>
        <el-button :loading="activeBulkAction === 'skipDuplicates'" :disabled="!canBulkDecide" @click="bulkDecide('skipExactDuplicates', false, 'skipDuplicates')">
          一键跳过完全相同文件
        </el-button>
        <el-button type="primary" :loading="applyBusy" :disabled="applyDisabled" @click="applyAll">
          确认应用全部决定
        </el-button>
      </div>
    </section>

    <details v-if="bulkResult && (bulkResult.failures.length || bulkResult.conflicts.length)" class="review-notice">
      <summary>查看批量复核明细（{{ bulkResult.failed }} 组保存失败，{{ bulkResult.conflicts.length }} 组需复核）</summary>
      <ul>
        <li v-for="group in [...bulkResult.failures, ...bulkResult.conflicts]" :key="group.groupId">
          {{ group.groupId }} · {{ group.reason }}
        </li>
      </ul>
    </details>

    <div v-if="errorMessage" class="review-notice review-notice--error" role="alert">
      <span>{{ errorMessage }}</span>
      <el-button link type="danger" @click="loadPage">重新加载</el-button>
    </div>

    <section v-if="reviewPage" class="review-summary" aria-label="审核进度">
      <div><span>待决定</span><strong>{{ reviewPage.summary.open }}</strong></div>
      <div><span>已确认</span><strong>{{ reviewPage.summary.confirmed }}</strong></div>
      <div><span>已暂缓</span><strong>{{ reviewPage.summary.deferred }}</strong></div>
      <div><span>已锁定</span><strong>{{ reviewPage.summary.locked }}</strong></div>
      <div><span>已应用</span><strong>{{ reviewPage.summary.applied }}</strong></div>
      <div><span>冲突/失败</span><strong>{{ reviewPage.summary.conflict + reviewPage.summary.failed }}</strong></div>
      <p role="status" aria-live="polite">
        共 {{ reviewPage.totalCount }} 组；{{ reviewPage.status === 'awaitingReview' ? '存在待决定、暂缓或冲突/失败组时不能应用。' : '当前批次已离开待复核状态，决定仅供查看。' }}
      </p>
    </section>

    <section v-if="reviewPage" class="review-filter-bar" aria-label="按审核状态筛选">
      <el-radio-group v-model="statusFilter" size="default" aria-label="审核状态筛选">
        <el-radio-button value="all">全部</el-radio-button>
        <el-radio-button value="open">待处理</el-radio-button>
        <el-radio-button value="deferred">已延后</el-radio-button>
        <el-radio-button value="decided">已决定</el-radio-button>
        <el-radio-button value="applied">已应用</el-radio-button>
      </el-radio-group>
      <span class="review-filter-bar__meta" role="status" aria-live="polite">
        当前页显示 {{ filteredGroups.length }} / {{ reviewPage.groups.length }} 组
      </span>
    </section>

    <div v-loading="loading" class="review-groups" aria-live="polite">
      <MusicImportReviewGroupCard
        v-for="group in filteredGroups"
        :key="group.id"
        :group="group"
        :draft="draftFor(group)"
        :sequence="(pagination.page - 1) * pagination.pageSize + (groupIndexById.get(group.id) ?? 0) + 1"
        :busy="savingGroupId === group.id"
        :batch-read-only="reviewPage?.status !== 'awaitingReview'"
        :active-preview-key="activePreviewKey"
        @decision-change="setDecision(group, $event)"
        @candidate-change="setCandidate(group, $event)"
        @preview-change="activePreviewKey = $event"
        @save="saveGroup(group)"
      />
      <div v-if="!loading && reviewPage?.totalCount === 0" class="review-empty" role="status">
        当前任务尚未生成需要人工复核的候选组。
      </div>
      <div
        v-else-if="!loading && reviewPage && filteredGroups.length === 0"
        class="review-empty"
        role="status"
      >
        <p>当前筛选条件下没有审核组。</p>
        <el-button link type="primary" @click="statusFilter = 'all'">查看本页全部组</el-button>
      </div>
    </div>

    <AdminPagination
      v-if="reviewPage && reviewPage.totalCount > 0"
      v-model:current-page="pagination.page"
      v-model:page-size="pagination.pageSize"
      :total="reviewPage.totalCount"
      @current-change="loadPage"
      @size-change="handlePageSizeChange"
    />
  </div>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { ElMessage, ElMessageBox } from 'element-plus'
import { ArrowLeft } from '@element-plus/icons-vue'
import musicImports from '@/api/musicImports'
import AdminPagination from '@/components/AdminPagination.vue'
import MusicImportReviewGroupCard from './MusicImportReviewGroupCard.vue'
import type {
  MusicImportBulkResult,
  MusicImportBulkStrategy,
  MusicImportDecisionKind,
  MusicImportReviewGroup,
  MusicImportReviewPage
} from '@/types/musicImport'
import {
  buildApplyRequest,
  buildDecisionRequest,
  canApplyReviewSummary,
  createReviewDecisionDraft,
  filterReviewGroupsByStatus,
  normalizeReviewConflict,
  type MusicImportReviewDecisionDraft,
  type MusicImportReviewStatusFilter
} from '@/utils/musicImportReview'
import { getApiErrorMessage } from '@/utils/apiError'
import { createLatestRequestGate } from '@/utils/latestRequest'

const route = useRoute()
const router = useRouter()
const batchId = computed(() => String(route.params.jobId ?? ''))
const reviewPage = ref<MusicImportReviewPage | null>(null)
const loading = ref(false)
const bulkBusy = ref(false)
const activeBulkAction = ref<string | null>(null)
const bulkResult = ref<MusicImportBulkResult>()
const applyBusy = ref(false)
const savingGroupId = ref<string | null>(null)
const errorMessage = ref('')
const statusFilter = ref<MusicImportReviewStatusFilter>('all')
const activePreviewKey = ref<string | null>(null)
const pagination = reactive({ page: 1, pageSize: 10 })
const drafts = reactive<Record<string, MusicImportReviewDecisionDraft>>({})
const draftVersions = new Map<string, number>()
const pageRequestGate = createLatestRequestGate()
let disposed = false

const filteredGroups = computed(() =>
  filterReviewGroupsByStatus(reviewPage.value?.groups ?? [], statusFilter.value)
)

const groupIndexById = computed(() => {
  const map = new Map<string, number>()
  const groups = reviewPage.value?.groups ?? []
  groups.forEach((group, index) => map.set(group.id, index))
  return map
})

const applyDisabled = computed(() => {
  const page = reviewPage.value
  if (!page || page.status !== 'awaitingReview' || bulkBusy.value || applyBusy.value || page.totalCount === 0) return true
  return !canApplyReviewSummary(page.summary, page.totalCount)
})

const canBulkDecide = computed(() => Boolean(
  reviewPage.value &&
  reviewPage.value.status === 'awaitingReview' &&
  !bulkBusy.value && !applyBusy.value && !savingGroupId.value &&
  (reviewPage.value.summary.open > 0 || reviewPage.value.summary.deferred > 0)
))

function resetDraft(group: MusicImportReviewGroup): MusicImportReviewDecisionDraft {
  const created = createReviewDecisionDraft(group)
  drafts[group.id] = created
  draftVersions.set(group.id, group.version)
  return created
}

function clearAllDrafts() {
  for (const key of Object.keys(drafts)) {
    delete drafts[key]
  }
  draftVersions.clear()
}

async function loadPage() {
  const currentBatchId = batchId.value
  if (!currentBatchId) return
  const requestToken = pageRequestGate.begin()
  loading.value = true
  errorMessage.value = ''
  activePreviewKey.value = null
  try {
    const response = await musicImports.listReviewGroups(currentBatchId, {
      page: pagination.page,
      pageSize: pagination.pageSize
    })
    if (!pageRequestGate.isLatest(requestToken)) return
    reviewPage.value = response
    for (const group of response.groups) {
      if (!drafts[group.id] || draftVersions.get(group.id) !== group.version) {
        resetDraft(group)
      }
    }
  } catch (error) {
    if (!pageRequestGate.isLatest(requestToken)) return
    errorMessage.value = getApiErrorMessage(error, '审核候选加载失败')
  } finally {
    if (pageRequestGate.isLatest(requestToken)) loading.value = false
  }
}

function handlePageSizeChange(size: number) {
  pagination.pageSize = size
  pagination.page = 1
  void loadPage()
}

function draftFor(group: MusicImportReviewGroup): MusicImportReviewDecisionDraft {
  const existing = drafts[group.id]
  if (existing && draftVersions.get(group.id) === group.version) return existing
  return resetDraft(group)
}

function setDecision(group: MusicImportReviewGroup, decisionKind: MusicImportDecisionKind) {
  const draft = draftFor(group)
  draft.decisionKind = decisionKind
  if (decisionKind !== 'createTrack' && decisionKind !== 'replaceExistingTrack') {
    draft.candidateId = null
  }
}

function setCandidate(group: MusicImportReviewGroup, candidateId: string) {
  draftFor(group).candidateId = candidateId
}

async function saveGroup(group: MusicImportReviewGroup) {
  if (disposed || reviewPage.value?.status !== 'awaitingReview' || savingGroupId.value || bulkBusy.value || applyBusy.value) return
  const currentBatch = batchId.value
  savingGroupId.value = group.id
  try {
    const request = buildDecisionRequest(group, draftFor(group))
    const updated = await musicImports.saveReviewDecision(group.id, request)
    if (disposed || batchId.value !== currentBatch) return
    replaceVisibleGroup(updated)
    resetDraft(updated)
    ElMessage.success('本组决定已保存')
    await loadPage()
  } catch (error) {
    if (disposed || batchId.value !== currentBatch) return
    const current = normalizeReviewConflict(error)
    if (current) {
      replaceVisibleGroup(current)
      resetDraft(current)
      await loadPage()
      ElMessage.warning('审核组或目标音频已变化，请根据刷新后的信息重新确认')
    } else {
      ElMessage.error(getApiErrorMessage(error, '审核决定保存失败'))
    }
  } finally {
    if (!disposed && batchId.value === currentBatch) savingGroupId.value = null
  }
}

async function bulkDecide(strategy: MusicImportBulkStrategy, quick: boolean, actionKey: string) {
  const currentBatch = batchId.value
  if (quick) {
    try {
      await ElMessageBox.confirm(
        '仅当整个批次分析成功且所有候选均为无冲突新曲时，确认并提交入库。',
        '确认快速入库',
        { type: 'warning', confirmButtonText: '确认入库' }
      )
    } catch {
      return
    }
  }
  if (disposed || batchId.value !== currentBatch || !canBulkDecide.value) return
  bulkBusy.value = true
  activeBulkAction.value = actionKey
  try {
    const result = await musicImports.bulkDecide(currentBatch, strategy, quick)
    if (disposed || batchId.value !== currentBatch) return
    bulkResult.value = result
    if (result.lockedForApply) {
      ElMessage.success('无冲突新曲已提交入库')
      await router.push({ name: 'MusicImportDetail', params: { jobId: currentBatch } })
    } else {
      ElMessage.info(`已确认新建 ${result.created} 组，跳过 ${result.skipped} 组，${result.failed} 组未保存`)
      await loadPage()
    }
  } catch (error) {
    if (!disposed && batchId.value === currentBatch) {
      ElMessage.error(getApiErrorMessage(error, '批量复核失败'))
    }
  } finally {
    if (!disposed && batchId.value === currentBatch) {
      bulkBusy.value = false
      activeBulkAction.value = null
    }
  }
}

async function applyAll() {
  if (disposed || applyDisabled.value) return
  applyBusy.value = true
  const currentBatchId = batchId.value
  try {
    const groups = await loadAllGroups()
    if (disposed || currentBatchId !== batchId.value) return
    const countItems = (decision: MusicImportDecisionKind) =>
      groups.filter(group => group.status === 'confirmed').reduce((count, group) => count + group.candidates.filter(item => item.decision === decision).length, 0)
    const create = countItems('createTrack') + countItems('treatAsSeparateRecording')
    const replace = countItems('replaceExistingTrack')
    const skip = countItems('skip') + countItems('rejectDuplicate') + countItems('keepExistingTrack')
    const unresolved = groups.filter(group => group.status !== 'confirmed' && group.status !== 'applied').length
    const request = buildApplyRequest(groups, reviewPage.value?.totalCount ?? 0)
    try {
      await ElMessageBox.confirm(
        `新建 ${create} 首，替换 ${replace} 首，跳过 ${skip} 个候选，未决 ${unresolved} 组。`,
        '确认应用全部决定',
        { confirmButtonText: '确认应用并入库', cancelButtonText: '继续检查', type: 'warning' }
      )
    } catch {
      return
    }
    if (disposed || currentBatchId !== batchId.value) return
    await musicImports.applyReview(currentBatchId, request)
    if (disposed) return
    ElMessage.success('全部决定已锁定，正在按确认结果入库')
    await router.push({ name: 'MusicImportDetail', params: { jobId: currentBatchId } })
  } catch (error) {
    if (disposed || currentBatchId !== batchId.value) return
    const current = normalizeReviewConflict(error)
    if (current) {
      replaceVisibleGroup(current)
      resetDraft(current)
      await loadPage()
      ElMessage.warning('应用前发现版本冲突，已刷新冲突组')
    } else {
      ElMessage.error(getApiErrorMessage(error, '应用审核决定失败'))
    }
  } finally {
    if (!disposed && currentBatchId === batchId.value) applyBusy.value = false
  }
}

async function loadAllGroups(): Promise<MusicImportReviewGroup[]> {
  const currentBatchId = batchId.value
  const first = await musicImports.listReviewGroups(currentBatchId, { page: 1, pageSize: 100 })
  const all = [...first.groups]
  for (let page = 2; page <= first.totalPages; page += 1) {
    const next = await musicImports.listReviewGroups(currentBatchId, { page, pageSize: 100 })
    all.push(...next.groups)
  }
  if (all.length !== first.totalCount) throw new Error('未能加载全部审核组，请刷新后重试。')
  return all
}

function replaceVisibleGroup(updated: MusicImportReviewGroup) {
  if (!reviewPage.value) return
  reviewPage.value.groups = reviewPage.value.groups.map(group =>
    group.id === updated.id ? updated : group)
}

watch(batchId, (nextBatchId, previousBatchId) => {
  if (nextBatchId === previousBatchId) return
  pageRequestGate.invalidate()
  loading.value = false
  reviewPage.value = null
  errorMessage.value = ''
  statusFilter.value = 'all'
  activePreviewKey.value = null
  savingGroupId.value = null
  bulkBusy.value = false
  bulkResult.value = undefined
  applyBusy.value = false
  pagination.page = 1
  clearAllDrafts()
  void loadPage()
})

onMounted(loadPage)

onBeforeUnmount(() => {
  disposed = true
  pageRequestGate.invalidate()
  activePreviewKey.value = null
})
</script>

<style scoped>
.review-page {
  display: flex;
  flex-direction: column;
  gap: 18px;
  padding-bottom: 24px;
  animation: reviewIn 0.32s ease-out;
}

@keyframes reviewIn {
  from { opacity: 0; transform: translateY(6px); }
  to { opacity: 1; transform: translateY(0); }
}

.review-nav,
.review-hero,
.review-summary {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
}

.review-nav {
  color: var(--text-muted);
  font: 12px/1.3 'SF Mono', ui-monospace, monospace;
}

.review-hero {
  padding: 24px;
  color: var(--text-primary);
  background: var(--bg-hero);
  border: 1px solid var(--border-accent);
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-card);
}

.review-hero__eyebrow {
  color: var(--text-cyan);
  font: 700 10px/1.2 'SF Mono', ui-monospace, monospace;
  letter-spacing: 0.14em;
}

.review-hero h1 {
  margin: 6px 0;
  color: var(--text-primary);
  font-size: clamp(24px, 3vw, 32px);
}

.review-hero p {
  max-width: 760px;
  margin: 0;
  color: var(--text-secondary);
  line-height: 1.65;
}

.review-hero__actions {
  display: flex;
  flex-wrap: wrap;
  justify-content: flex-end;
  gap: 8px;
}

.review-hero__actions .el-button {
  margin: 0;
}

.review-summary {
  display: grid;
  grid-template-columns: repeat(6, minmax(84px, 1fr)) minmax(220px, 2fr);
  padding: 14px 18px;
  color: var(--text-primary);
  background: var(--bg-panel);
  border: 1px solid var(--border-color);
  border-radius: var(--radius-md);
}

.review-summary div { display: grid; gap: 2px; }
.review-summary span { color: var(--text-muted); font-size: 11px; }
.review-summary strong { color: var(--text-primary); font: 700 22px/1 'SF Mono', ui-monospace, monospace; }
.review-summary p { margin: 0; color: var(--text-secondary); font-size: 12px; line-height: 1.5; }

.review-filter-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 12px;
}

.review-filter-bar__meta {
  color: var(--text-muted);
  font-size: 13px;
  font-variant-numeric: tabular-nums;
}

.review-groups {
  display: grid;
  align-content: start;
  gap: 14px;
}

.review-empty {
  padding: 40px;
  color: var(--text-secondary);
  text-align: center;
  background: var(--bg-panel-subtle);
  border: 1px solid var(--border-subtle);
  border-radius: var(--radius-md);
}

.review-empty p {
  margin: 0 0 8px;
}

.review-notice {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 15px;
  border-radius: var(--radius-md);
}

details.review-notice {
  display: block;
}

.review-notice--error {
  color: var(--text-danger);
  background: var(--bg-notice-danger);
  border: 1px solid var(--border-notice-danger);
}

@media (max-width: 767px) {
  .review-nav,
  .review-hero { align-items: stretch; flex-direction: column; }
  .review-hero { padding: 18px; }
  .review-hero__actions,
  .review-hero__actions .el-button { width: 100%; }
  .review-summary { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .review-summary p { grid-column: 1 / -1; }
}
</style>
