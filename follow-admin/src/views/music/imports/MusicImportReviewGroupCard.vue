<template>
  <article class="review-card" :aria-labelledby="`review-title-${group.id}`">
    <header class="review-card__header">
      <div>
        <span class="review-card__index">REVIEW {{ sequence }}</span>
        <h2 :id="`review-title-${group.id}`">{{ primaryTitle }}</h2>
        <p>{{ group.matchExplanation }}</p>
      </div>
      <div class="review-card__status">
        <el-tag :type="statusTone" effect="dark">{{ statusLabel }}</el-tag>
        <span v-if="group.overallSimilarity !== null">
          匹配度 {{ formatPercent(group.overallSimilarity) }}
        </span>
      </div>
    </header>

    <section v-if="group.existingTrack" class="existing-track" aria-label="匹配到的现有曲目">
      <div class="existing-track__header">
        <div class="existing-track__identity">
          <span class="existing-track__label">现有曲目</span>
          <strong>{{ group.existingTrack.title }}</strong>
        </div>
        <el-button
          link
          type="primary"
          :aria-label="`试听现有曲目：${group.existingTrack.title}`"
          @click="toggleExistingPreview"
        >
          {{ isExistingPreviewOpen ? '收起试听' : '试听现有曲目' }}
        </el-button>
      </div>

      <dl class="quality-facts existing-track__facts" aria-label="现有曲目音质参数">
        <div><dt>格式</dt><dd>{{ group.existingTrack.container || '未知' }}</dd></div>
        <div><dt>编码</dt><dd>{{ group.existingTrack.codec || '未知' }}</dd></div>
        <div><dt>压缩</dt><dd>{{ losslessLabel(group.existingTrack.isLossless) }}</dd></div>
        <div><dt>采样率</dt><dd>{{ sampleRateLabel(group.existingTrack.sampleRateHz) }}</dd></div>
        <div><dt>位深</dt><dd>{{ group.existingTrack.bitDepth ? `${group.existingTrack.bitDepth}-bit` : '未知' }}</dd></div>
        <div><dt>声道</dt><dd>{{ channelsLabel(group.existingTrack.channels) }}</dd></div>
        <div><dt>码率</dt><dd>{{ group.existingTrack.bitRateKbps ? `${group.existingTrack.bitRateKbps} kbps` : '未知' }}</dd></div>
        <div><dt>大小</dt><dd>{{ fileSizeLabel(group.existingTrack.fileSizeBytes) }}</dd></div>
        <div><dt>时长</dt><dd>{{ formatDurationMilliseconds(group.existingTrack.exactDurationMilliseconds) }}</dd></div>
      </dl>

      <audio
        v-if="isExistingPreviewOpen && existingStreamUrl"
        ref="existingAudioRef"
        :src="existingStreamUrl"
        controls
        preload="none"
        class="candidate__audio"
        :aria-label="`试听现有曲目：${group.existingTrack.title}`"
        @play="activatePreview(existingPreviewKey)"
        @error="handleExistingPreviewError"
      />
    </section>

    <div class="match-facts" aria-label="重复匹配依据">
      <span>类型 {{ matchKindLabel }}</span>
      <span v-if="group.minimumSegmentSimilarity !== null">
        最低片段 {{ formatPercent(group.minimumSegmentSimilarity) }}
      </span>
      <span v-if="group.coverageFraction !== null">
        覆盖 {{ formatPercent(group.coverageFraction) }}
      </span>
      <span v-if="group.alignmentOffsetFrames !== null">
        偏移 {{ group.alignmentOffsetFrames }} 帧
      </span>
    </div>

    <div class="candidate-grid" role="list" aria-label="候选音频文件">
      <section
        v-for="candidate in group.candidates"
        :key="candidate.id"
        class="candidate"
        :class="{
          'candidate--recommended': candidate.id === group.recommendedItemId,
          'candidate--selected': isAdministratorSelected(candidate.id)
        }"
        role="listitem"
      >
        <div class="candidate__headline">
          <div class="candidate__name">
            <strong :title="candidate.originalFileName">{{ candidate.originalFileName }}</strong>
            <span :title="candidate.sourceLabel">{{ candidate.sourceLabel }}</span>
          </div>
          <div class="candidate__badges">
            <span
              v-if="candidate.id === group.recommendedItemId"
              class="recommendation-badge"
            >系统建议</span>
            <span
              v-if="isAdministratorSelected(candidate.id)"
              class="selection-badge"
            >管理员已选择</span>
          </div>
        </div>

        <details class="quality-details">
          <summary>音频参数 · {{ candidate.container || '未知格式' }} · {{ losslessLabel(candidate.isLossless) }}</summary>
          <dl class="quality-facts">
            <div><dt>格式</dt><dd>{{ candidate.container || '未知' }}</dd></div>
            <div><dt>编码</dt><dd>{{ candidate.codec || '未知' }}</dd></div>
            <div><dt>压缩</dt><dd>{{ losslessLabel(candidate.isLossless) }}</dd></div>
            <div><dt>采样率</dt><dd>{{ sampleRateLabel(candidate.sampleRateHz) }}</dd></div>
            <div><dt>位深</dt><dd>{{ candidate.bitDepth ? `${candidate.bitDepth}-bit` : '未知' }}</dd></div>
            <div><dt>声道</dt><dd>{{ channelsLabel(candidate.channels) }}</dd></div>
            <div><dt>码率</dt><dd>{{ candidate.bitRateKbps ? `${candidate.bitRateKbps} kbps` : '未知' }}</dd></div>
            <div><dt>大小</dt><dd>{{ formatMusicImportBytes(candidate.sizeBytes) }}</dd></div>
            <div><dt>时长</dt><dd>{{ formatDurationMilliseconds(candidate.exactDurationMilliseconds) }}</dd></div>
          </dl>
        </details>

        <p
          v-if="candidate.id === group.recommendedItemId && group.recommendationExplanation"
          class="recommendation-copy"
        >
          {{ group.recommendationExplanation }}。这只是质量建议，不代表已选中。
        </p>

        <div class="candidate__controls">
          <el-radio
            v-if="requiresCandidate"
            :model-value="draft.candidateId"
            :value="candidate.id"
            :disabled="isReadOnly"
            :aria-label="`选择候选文件：${candidate.originalFileName}`"
            @change="emit('candidate-change', candidate.id)"
          >
            选择此文件
          </el-radio>
          <el-button
            v-if="candidate.previewAvailable && candidate.previewUrl"
            link
            type="primary"
            :aria-label="`试听：${candidate.originalFileName}`"
            @click="toggleCandidatePreview(candidate.id)"
          >
            {{ isCandidatePreviewOpen(candidate.id) ? '收起试听' : '试听' }}
          </el-button>
        </div>
        <audio
          v-if="isCandidatePreviewOpen(candidate.id) && candidate.previewAvailable && candidate.previewUrl"
          :ref="(el) => setCandidateAudioRef(candidate.id, el)"
          :src="candidate.previewUrl"
          controls
          preload="none"
          class="candidate__audio"
          :aria-label="`试听文件：${candidate.originalFileName}`"
          @play="activatePreview(candidatePreviewKey(candidate.id))"
          @error="handleCandidatePreviewError(candidate.id, candidate.previewUrl)"
        />
      </section>
    </div>

    <section class="decision-panel" aria-label="管理员审核决定">
      <div class="decision-panel__heading">
        <div>
          <strong>管理员决定</strong>
          <span>{{ isReadOnly ? readOnlyHint : '系统不会代替你勾选候选项' }}</span>
        </div>
        <span v-if="group.decisionKind" class="saved-decision" role="status">
          已保存：{{ decisionLabel(group.decisionKind) }}
        </span>
      </div>
      <el-radio-group
        :model-value="draft.decisionKind"
        :disabled="isReadOnly"
        class="decision-options"
        aria-label="选择审核决定"
        @change="emit('decision-change', $event as MusicImportDecisionKind)"
      >
        <el-radio value="createTrack">新建曲目</el-radio>
        <el-radio value="replaceExistingTrack" :disabled="isReadOnly || !group.existingTrackId">替换现有音频</el-radio>
        <el-radio value="keepExistingTrack" :disabled="isReadOnly || !group.existingTrackId">保留现有曲目</el-radio>
        <el-radio
          v-if="canTreatAsSeparateRecording(group.matchKind)"
          value="treatAsSeparateRecording"
        >作为不同录音</el-radio>
        <el-radio value="rejectDuplicate" :disabled="isReadOnly || !group.existingTrackId">拒绝重复文件</el-radio>
        <el-radio v-if="group.decisionKind === 'skip'" value="skip" disabled>跳过完全相同文件</el-radio>
        <el-radio value="defer">暂缓决定</el-radio>
      </el-radio-group>
      <div class="decision-panel__footer">
        <span>{{ isReadOnly ? readOnlyHint : '确认选择后，保存本组决定' }}</span>
        <el-button type="primary" :loading="busy" :disabled="isReadOnly" @click="emit('save')">
          保存本组决定
        </el-button>
      </div>
    </section>

    <div v-if="group.applyErrorMessage" class="review-error" role="alert">
      <strong>{{ group.applyErrorCode || 'APPLY_ERROR' }}</strong>
      <span>{{ group.applyErrorMessage }}</span>
    </div>
    <div v-if="group.cleanupErrorMessage" class="review-error" role="alert">
      <strong>{{ group.cleanupErrorCode || 'CLEANUP_ERROR' }}</strong>
      <span>{{ group.cleanupErrorMessage }}</span>
    </div>
  </article>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, ref, watch, type ComponentPublicInstance } from 'vue'
import { ElMessage } from 'element-plus'
import { refreshSession } from '@/api'
import type {
  MusicImportDecisionKind,
  MusicImportReviewGroup
} from '@/types/musicImport'
import { formatMusicImportBytes } from '@/types/musicImport'
import { buildTrackStreamUrl, createAudioPreviewRecovery } from '@/utils/audioPreview'
import { formatDurationMilliseconds } from '@/utils/formatters'
import {
  canTreatAsSeparateRecording,
  isFileSelectionDecision,
  isReviewGroupReadOnly,
  type MusicImportReviewDecisionDraft
} from '@/utils/musicImportReview'

const props = defineProps<{
  group: MusicImportReviewGroup
  draft: MusicImportReviewDecisionDraft
  sequence: number
  busy: boolean
  batchReadOnly?: boolean
  activePreviewKey?: string | null
}>()

const emit = defineEmits<{
  'decision-change': [value: MusicImportDecisionKind]
  'candidate-change': [value: string]
  'preview-change': [key: string | null]
  save: []
}>()

const localPreviewKey = ref<string | null>(null)
const existingAudioRef = ref<HTMLAudioElement | null>(null)
const candidateAudioRefs = new Map<string, HTMLAudioElement>()

const effectivePreviewKey = computed(() =>
  props.activePreviewKey !== undefined ? props.activePreviewKey : localPreviewKey.value
)

const existingPreviewKey = computed(() => `${props.group.id}:existing`)
const isExistingPreviewOpen = computed(() => effectivePreviewKey.value === existingPreviewKey.value)

const existingStreamUrl = computed(() =>
  props.group.existingTrack ? buildTrackStreamUrl(props.group.existingTrack.id) : ''
)

const isReadOnly = computed(() =>
  Boolean(props.batchReadOnly) || isReviewGroupReadOnly(props.group.status)
)
const readOnlyHint = computed(() => {
  if (props.batchReadOnly) return '当前批次不在待复核状态，决定仅供查看'
  return props.group.status === 'applied' ? '该组决定已应用，无法修改' : '该组决定已锁定，无法修改'
})

const previewRecovery = createAudioPreviewRecovery({
  refreshSession,
  onFatalError: () => {
    ElMessage.error('音频试听加载失败，请稍后重试')
  }
})

const requiresCandidate = computed(() =>
  props.draft.decisionKind === 'createTrack' ||
  props.draft.decisionKind === 'replaceExistingTrack')

const primaryTitle = computed(() => props.group.candidates[0]?.extractedTitle ||
  props.group.candidates[0]?.originalFileName || '未命名候选组')

const statusLabel = computed(() => ({
  open: '待决定',
  confirmed: '已确认',
  locked: '已锁定',
  applied: '已应用',
  deferred: '已暂缓',
  conflict: '版本冲突',
  failed: '应用失败'
}[props.group.status]))

const statusTone = computed(() => ({
  open: 'warning',
  confirmed: 'success',
  locked: 'primary',
  applied: 'success',
  deferred: 'info',
  conflict: 'danger',
  failed: 'danger'
}[props.group.status] as 'warning' | 'success' | 'primary' | 'info' | 'danger'))

const matchKindLabel = computed(() => ({
  none: '无确定匹配',
  exactSha256: '内容哈希一致',
  acousticFingerprint: '声学指纹相似',
  userSeparated: '人工区分录音'
}[props.group.matchKind]))

function candidatePreviewKey(candidateId: string): string {
  return `${props.group.id}:candidate:${candidateId}`
}

function isCandidatePreviewOpen(candidateId: string): boolean {
  return effectivePreviewKey.value === candidatePreviewKey(candidateId)
}

function setPreviewKey(nextKey: string | null) {
  localPreviewKey.value = nextKey
  emit('preview-change', nextKey)
}

function activatePreview(key: string) {
  if (effectivePreviewKey.value !== key) {
    setPreviewKey(key)
  }
}

function toggleExistingPreview() {
  const key = existingPreviewKey.value
  if (effectivePreviewKey.value === key) {
    releaseAudioElement(existingAudioRef.value)
    setPreviewKey(null)
    return
  }
  if (existingStreamUrl.value) {
    previewRecovery.reset(existingStreamUrl.value)
  }
  setPreviewKey(key)
}

function toggleCandidatePreview(candidateId: string) {
  const key = candidatePreviewKey(candidateId)
  if (effectivePreviewKey.value === key) {
    releaseAudioElement(candidateAudioRefs.get(candidateId) ?? null)
    setPreviewKey(null)
    return
  }
  const candidate = props.group.candidates.find(item => item.id === candidateId)
  if (candidate?.previewUrl) {
    previewRecovery.reset(candidate.previewUrl)
  }
  setPreviewKey(key)
}

function setCandidateAudioRef(
  candidateId: string,
  el: Element | ComponentPublicInstance | null
) {
  if (el instanceof HTMLAudioElement) {
    candidateAudioRefs.set(candidateId, el)
  } else {
    candidateAudioRefs.delete(candidateId)
  }
}

function releaseAudioElement(audio: HTMLAudioElement | null | undefined) {
  if (!audio) return
  if (!audio.paused) {
    audio.pause()
  }
  audio.removeAttribute('src')
  audio.load()
}

watch(effectivePreviewKey, (activeKey) => {
  if (activeKey !== existingPreviewKey.value) {
    releaseAudioElement(existingAudioRef.value)
  }
  for (const [candidateId, audio] of candidateAudioRefs.entries()) {
    if (activeKey !== candidatePreviewKey(candidateId)) {
      releaseAudioElement(audio)
    }
  }
})

async function handleExistingPreviewError() {
  const url = existingStreamUrl.value
  if (!url) return
  const key = existingPreviewKey.value
  await previewRecovery.handleError(
    url,
    existingAudioRef.value,
    () => effectivePreviewKey.value === key
  )
}

async function handleCandidatePreviewError(candidateId: string, previewUrl: string | null) {
  if (!previewUrl) return
  const key = candidatePreviewKey(candidateId)
  await previewRecovery.handleError(
    previewUrl,
    candidateAudioRefs.get(candidateId),
    () => effectivePreviewKey.value === key
  )
}

onBeforeUnmount(() => {
  releaseAudioElement(existingAudioRef.value)
  for (const audio of candidateAudioRefs.values()) {
    releaseAudioElement(audio)
  }
  candidateAudioRefs.clear()
  previewRecovery.reset()
})

function isAdministratorSelected(candidateId: string): boolean {
  const effectiveDecision = props.draft.decisionKind ?? props.group.decisionKind
  if (!isFileSelectionDecision(effectiveDecision)) return false
  if (props.draft.decisionKind === 'treatAsSeparateRecording') return true
  if (props.draft.decisionKind !== null) return props.draft.candidateId === candidateId
  return props.group.selectedItemIds.includes(candidateId)
}

function losslessLabel(value: boolean | null): string {
  return value === true ? '无损' : value === false ? '有损' : '未知'
}

function sampleRateLabel(value: number | null): string {
  return value === null ? '未知' : `${Number((value / 1000).toFixed(1))} kHz`
}

function channelsLabel(value: number | null): string {
  if (value === null) return '未知'
  if (value === 1) return '单声道'
  if (value === 2) return '双声道'
  return `${value} 声道`
}

function fileSizeLabel(value: number | null): string {
  return value === null ? '未知' : formatMusicImportBytes(value)
}

function formatPercent(value: number): string {
  return `${(value * 100).toFixed(1)}%`
}

function decisionLabel(value: MusicImportDecisionKind): string {
  return {
    createTrack: '新建曲目',
    replaceExistingTrack: '替换现有音频',
    keepExistingTrack: '保留现有曲目',
    treatAsSeparateRecording: '作为不同录音',
    rejectDuplicate: '拒绝重复文件',
    skip: '跳过完全相同文件',
    defer: '暂缓决定'
  }[value]
}
</script>

<style scoped>
.review-card {
  display: grid;
  gap: 16px;
  padding: 22px;
  color: var(--text-primary);
  background: var(--bg-panel);
  border: 1px solid var(--border-color);
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-card);
}

.review-card__header,
.candidate__headline,
.decision-panel__heading,
.decision-panel__footer {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 16px;
}

.review-card__index {
  color: var(--text-cyan);
  font: 700 10px/1.2 'SF Mono', ui-monospace, monospace;
  letter-spacing: 0.14em;
}

.review-card h2 {
  margin: 5px 0;
  color: var(--text-primary);
  font-size: 20px;
  overflow-wrap: anywhere;
}

.review-card__header p {
  margin: 0;
  color: var(--text-secondary);
}

.review-card__status {
  display: grid;
  justify-items: end;
  gap: 8px;
  white-space: nowrap;
  color: var(--text-secondary);
  font: 12px/1.3 'SF Mono', ui-monospace, monospace;
}

.existing-track {
  display: grid;
  gap: 12px;
  padding: 14px 16px;
  background: var(--bg-cyan-subtle);
  border-left: 3px solid var(--border-cyan);
  border-radius: 0 var(--radius-sm) var(--radius-sm) 0;
}

.existing-track__header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px 16px;
}

.existing-track__identity {
  display: flex;
  align-items: baseline;
  flex-wrap: wrap;
  gap: 8px 12px;
  min-width: 0;
}

.existing-track__identity strong {
  color: var(--text-primary);
  overflow-wrap: anywhere;
}

.existing-track__label {
  color: var(--text-cyan);
  font-size: 12px;
  font-weight: 600;
}

.existing-track__facts {
  grid-template-columns: repeat(auto-fit, minmax(110px, 1fr));
}

.match-facts {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px 14px;
  padding: 11px 13px;
  background: var(--bg-surface);
  border-left: 3px solid var(--border-accent);
  border-radius: 0 var(--radius-sm) var(--radius-sm) 0;
  color: var(--text-secondary);
  font-size: 12px;
}

.candidate-grid {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(min(100%, 300px), 1fr));
  gap: 12px;
}

.candidate {
  display: grid;
  align-content: start;
  gap: 13px;
  padding: 16px;
  background: var(--bg-surface);
  border: 1px solid var(--border-color);
  border-radius: var(--radius-md);
}

.candidate--recommended {
  background: var(--bg-notice-warning);
  border-color: var(--border-notice-warning);
}

.candidate--selected {
  outline: 2px solid var(--border-notice-success);
  outline-offset: -2px;
}

.candidate__name {
  display: grid;
  min-width: 0;
  gap: 4px;
}

.candidate__name strong,
.candidate__name span {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.candidate__name strong {
  color: var(--text-primary);
}

.candidate__name span {
  color: var(--text-muted);
  font: 11px/1.3 'SF Mono', ui-monospace, monospace;
}

.candidate__badges {
  display: flex;
  flex-wrap: wrap;
  justify-content: flex-end;
  gap: 5px;
}

.recommendation-badge,
.selection-badge,
.saved-decision {
  padding: 4px 8px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 500;
}

.recommendation-badge {
  color: var(--text-warning);
  background: var(--bg-badge-warning);
  border: 1px solid var(--border-notice-warning);
}

.selection-badge,
.saved-decision {
  color: var(--text-success);
  background: var(--bg-badge-success);
  border: 1px solid var(--border-notice-success);
}

.quality-facts {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 9px;
  margin: 0;
}

.quality-facts div { min-width: 0; }
.quality-facts dt { color: var(--text-muted); font-size: 10px; }
.quality-facts dd { margin: 2px 0 0; color: var(--text-primary); font-size: 12px; overflow-wrap: anywhere; }

.recommendation-copy {
  margin: 0;
  color: var(--text-warning);
  font-size: 12px;
  line-height: 1.6;
}

.candidate__controls {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
}

.candidate__audio { width: 100%; height: 38px; }

.decision-panel {
  display: grid;
  gap: 14px;
  padding: 16px;
  background: var(--bg-panel-subtle);
  border: 1px solid var(--border-accent);
  border-radius: var(--radius-md);
}

.decision-panel__heading > div { display: grid; gap: 3px; }
.decision-panel__heading strong { color: var(--text-primary); }
.decision-panel__heading span,
.decision-panel__footer > span { color: var(--text-secondary); font-size: 12px; }
.decision-options { display: flex; flex-wrap: wrap; gap: 6px 18px; }
.decision-options :deep(.el-radio) { margin-right: 0; color: var(--text-primary); }

.review-error {
  display: grid;
  gap: 4px;
  padding: 10px 12px;
  color: var(--text-danger);
  background: var(--bg-notice-danger);
  border: 1px solid var(--border-notice-danger);
  border-radius: var(--radius-sm);
}

.quality-details {
  margin: 4px 0;
  border-top: 1px solid var(--border-subtle);
  border-bottom: 1px solid var(--border-subtle);
}

.quality-details summary {
  cursor: pointer;
  padding: 12px 0;
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.6;
}

.quality-details[open] summary {
  color: var(--text-primary);
}

@media (max-width: 767px) {
  .review-card { padding: 15px; }
  .review-card__header,
  .candidate__headline,
  .decision-panel__heading,
  .decision-panel__footer { align-items: stretch; flex-direction: column; }
  .review-card__status { justify-items: start; white-space: normal; }
  .candidate__badges { justify-content: flex-start; }
  .quality-facts { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .decision-panel__footer .el-button { width: 100%; }
}
</style>
