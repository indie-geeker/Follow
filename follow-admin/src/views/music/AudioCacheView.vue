<template>
  <div class="audio-cache-page">
    <div class="page-header">
      <p class="page-subtitle">把歌曲提前转成在线播放音质，听众点开即可播放，无需等待转码。</p>
      <div class="page-actions">
        <el-button :loading="loading" @click="load()">刷新</el-button>
        <el-button :disabled="!status?.transcodingAvailable" :loading="checking" @click="recheck">重新检查</el-button>
      </div>
    </div>

    <p v-if="error" class="inline-notice inline-notice--danger" role="alert">{{ error }}</p>
    <p v-if="status && !status.transcodingEnabled" class="inline-notice inline-notice--warning" role="alert">
      服务器已通过部署配置关闭转码，所有歌曲直接播放原始文件，此处的设置暂不生效。
    </p>
    <p v-else-if="status && !status.transcodingAvailable" class="inline-notice inline-notice--warning" role="alert">
      转码服务尚未就绪。如果刚启动请稍候；若持续出现，请检查服务器上的 FFmpeg 与缓存目录权限。
    </p>

    <template v-if="status">
      <section class="operations-panel cache-panel" aria-labelledby="usage-title">
        <div class="panel-head">
          <h2 id="usage-title">缓存用量</h2>
          <el-tag size="small" type="info">{{ mode.label }}</el-tag>
        </div>
        <p class="usage-line">
          <strong>{{ formatBytes(status.usedBytes) }}</strong> / {{ formatBytes(status.maxCacheBytes) }}
          <span>{{ status.fileCount.toLocaleString('zh-CN') }} 个文件 · 磁盘剩余 {{ formatBytes(status.freeDiskBytes) }}</span>
        </p>
        <div
          class="usage-bar"
          role="progressbar"
          aria-label="缓存用量"
          aria-valuemin="0"
          aria-valuemax="100"
          :aria-valuenow="usedPercent"
        >
          <span :style="{ width: `${usedPercent}%` }"></span>
        </div>
        <p class="hint">{{ mode.hint }}</p>
      </section>

      <section class="operations-panel cache-panel" aria-labelledby="settings-title">
        <div class="panel-head"><h2 id="settings-title">设置</h2></div>
        <el-form label-position="top" :disabled="saving" @submit.prevent="save">
          <el-form-item label="缓存容量">
            <div class="field-row">
              <el-radio-group v-model="form.useDefault" aria-label="缓存容量来源">
                <el-radio :value="true">部署默认（{{ formatBytes(status.defaultMaxCacheBytes) }}）</el-radio>
                <el-radio :value="false">自定义</el-radio>
              </el-radio-group>
              <template v-if="!form.useDefault">
                <el-input-number
                  v-model="form.gigabytes"
                  :min="status.minCacheBytes / GIB"
                  :max="maxGigabytes"
                  :step="1"
                  :precision="1"
                  aria-label="自定义缓存容量（GB）"
                />
                <span>GB</span>
              </template>
            </div>
            <p class="hint">
              预缓存最多使用其中 80%（{{ formatBytes(formLimit * 0.8) }}），其余留给随机点播。空间不足时优先删除最久未播放且不在预缓存中的文件。
            </p>
          </el-form-item>
          <el-form-item label="预缓存音质">
            <el-checkbox
              v-for="(label, quality) in qualityLabels"
              :key="quality"
              :model-value="form.qualities.includes(quality)"
              :label="label"
              @change="toggleQuality(quality, $event === true)"
            />
            <p class="hint">
              只对在客户端选择了相同音质的听众有效；音质设为「原始」时直接播放原文件，不使用缓存。每多选一种音质，占用空间相应增加。
            </p>
          </el-form-item>
          <el-form-item label="收藏歌曲">
            <el-checkbox v-model="form.favorites" label="自动预缓存所有用户收藏的歌曲" />
            <p class="hint">新收藏的歌曲约一分钟内加入。容量不足时，预缓存列表优先，其次是收藏人数最多的歌曲。</p>
          </el-form-item>
          <div class="field-row">
            <el-button type="primary" native-type="submit" :loading="saving" :disabled="!dirty || capacityMissing || form.qualities.length === 0">
              保存设置
            </el-button>
            <el-button v-if="dirty" @click="resetForm">撤销修改</el-button>
            <span v-if="capacityMissing" class="form-error" role="alert">请输入缓存容量，或选择部署默认</span>
            <span v-if="form.qualities.length === 0" class="form-error" role="alert">请至少选择一种音质</span>
          </div>
        </el-form>
      </section>

      <section class="operations-panel cache-panel" aria-labelledby="tracks-title">
        <div class="panel-head">
          <h2 id="tracks-title">预缓存歌曲</h2>
          <div class="page-actions">
            <el-button v-if="status.precache.listedTracks > 0" @click="clearList">清空列表</el-button>
            <el-button @click="openSearch">搜索添加</el-button>
            <el-button type="primary" @click="openUpload">上传歌单</el-button>
          </div>
        </div>
        <p class="inline-notice" :class="{ [`inline-notice--${summary.tone}`]: summary.tone !== 'info' }" role="status">
          {{ summary.text }}
        </p>
        <p class="hint">
          列表 {{ status.precache.listedTracks }} 首<template v-if="status.precache.favorites">
            · 收藏 {{ status.precache.favoriteTracks }} 首</template>
          · 合计 {{ status.precache.totalTracks }} 首 · 约需 {{ formatBytes(status.precache.neededBytes) }}，可用
          {{ formatBytes(status.precacheBudgetBytes) }}
        </p>
        <el-select v-model="stateFilter" class="state-filter" aria-label="按状态筛选" @change="load(1)">
          <el-option label="全部状态" value="all" />
          <el-option
            v-for="(label, state) in trackStateLabels"
            :key="state"
            :label="`${label}（${status.precache.counts[state] ?? 0}）`"
            :value="state"
          />
        </el-select>
        <el-table
          v-loading="loading"
          :data="tracks"
          row-key="trackId"
          :empty-text="stateFilter !== 'all' ? '没有处于该状态的歌曲' : '上传歌单、搜索添加，或开启收藏歌曲预缓存'"
        >
          <el-table-column label="歌曲" min-width="180">
            <template #default="{ row }">
              <div class="track-cell">
                <strong>{{ row.title }}</strong>
                <span>{{ [row.artist, row.album].filter(Boolean).join(' · ') || '未知艺术家' }}</span>
              </div>
            </template>
          </el-table-column>
          <el-table-column label="状态" width="120">
            <template #default="{ row }">
              <el-tag size="small" :type="stateType(row.state)">{{ row.error || stateLabel(row.state) }}</el-tag>
            </template>
          </el-table-column>
          <el-table-column label="来源" width="125">
            <template #default="{ row }">
              <div class="source-tags">
                <el-tag v-if="row.listed" size="small">列表</el-tag>
                <el-tag v-if="row.favoriteCount > 0" size="small" type="info">{{ row.favoriteCount }} 人收藏</el-tag>
              </div>
            </template>
          </el-table-column>
          <el-table-column label="大小" width="105">
            <template #default="{ row }">
              {{ row.bytes ? `${row.state === 'cached' ? '' : '约 '}${formatBytes(row.bytes)}` : '—' }}
            </template>
          </el-table-column>
          <el-table-column label="操作" width="100">
            <template #default="{ row }">
              <el-button v-if="row.listed" link type="danger" :aria-label="`移出列表：${row.title}`" @click="remove(row)">
                移出列表
              </el-button>
            </template>
          </el-table-column>
        </el-table>
        <AdminPagination
          v-model:current-page="page"
          v-model:page-size="pageSize"
          :total="total"
          @current-change="load()"
          @size-change="load(1)"
        />
      </section>
    </template>

    <el-dialog
      v-model="uploadVisible"
      append-to-body
      title="上传歌单"
      width="min(820px, calc(100vw - 32px))"
      :close-on-click-modal="false"
      @closed="resetUpload"
    >
      <template v-if="!lines">
        <p class="hint">
          支持 TXT、CSV、TSV、M3U / M3U8，最多 5000 首。文本每行一首，例如「周杰伦 - 晴天」、歌名或文件名；CSV 可包含“歌名、歌手、专辑”列。{{ mode.listHint }}
        </p>
        <div class="field-row upload-row">
          <el-upload
            :auto-upload="false"
            :show-file-list="false"
            accept=".txt,.csv,.tsv,.m3u,.m3u8"
            :on-change="readFile"
          >
            <el-button>选择文件</el-button>
          </el-upload>
          <span class="hint">{{ listFileName || '或直接粘贴到下方' }}</span>
        </div>
        <el-input
          v-model="listText"
          type="textarea"
          :rows="10"
          aria-label="歌单内容"
          placeholder="周杰伦 - 晴天"
          @input="listFileName = ''"
        />
      </template>
      <template v-else>
        <p class="inline-notice" role="status">
          识别 {{ lines.length }} 行：匹配 {{ countLines('matched') }} 行，需要选择 {{ countLines('ambiguous') }} 行，未找到
          {{ countLines('unmatched') }} 行。
        </p>
        <el-table :data="shownLines" row-key="line" max-height="46dvh" class="match-table">
          <el-table-column prop="line" label="行" width="64" />
          <el-table-column prop="text" label="歌单内容" min-width="200" show-overflow-tooltip />
          <el-table-column label="曲库中的歌曲" min-width="300">
            <template #default="{ row }">
              <span v-if="row.state === 'unmatched'" class="hint">曲库中未找到</span>
              <el-select
                v-else-if="row.state === 'ambiguous'"
                v-model="choices[row.line]"
                clearable
                placeholder="有多个可能，请选择或留空跳过"
                :aria-label="`为第 ${row.line} 行选择歌曲`"
              >
                <el-option
                  v-for="candidate in row.candidates"
                  :key="candidate.id"
                  :label="describeCandidate(candidate)"
                  :value="candidate.id"
                />
              </el-select>
              <span v-else>
                {{ describeCandidate(row.candidates[0]) }}
                <span v-if="row.candidates.length > 1" class="hint">等 {{ row.candidates.length }} 个版本</span>
              </span>
            </template>
          </el-table-column>
        </el-table>
        <AdminPagination v-model:current-page="linePage" v-model:page-size="linePageSize" :total="orderedLines.length" />
      </template>
      <p v-if="uploadError" class="inline-notice inline-notice--danger" role="alert">{{ uploadError }}</p>
      <template #footer>
        <el-button :disabled="uploading" @click="uploadVisible = false">取消</el-button>
        <template v-if="lines">
          <el-button :disabled="uploading" @click="lines = null">返回修改</el-button>
          <el-button type="primary" :loading="uploading" :disabled="selectedIds.length === 0" @click="addMatched">
            加入 {{ selectedIds.length }} 首
          </el-button>
        </template>
        <el-button v-else type="primary" :loading="uploading" :disabled="!listText.trim()" @click="match">匹配曲库</el-button>
      </template>
    </el-dialog>

    <el-dialog v-model="searchVisible" append-to-body destroy-on-close title="搜索添加" width="min(560px, calc(100vw - 32px))">
      <el-select
        v-model="searchIds"
        multiple
        filterable
        remote
        clearable
        class="search-select"
        placeholder="输入歌名、艺术家或专辑"
        aria-label="搜索歌曲"
        :remote-method="search"
        :loading="searching"
      >
        <el-option v-for="track in searchOptions" :key="track.id" :label="describeCandidate(track)" :value="track.id" />
      </el-select>
      <template #footer>
        <el-button @click="searchVisible = false">取消</el-button>
        <el-button type="primary" :loading="uploading" :disabled="searchIds.length === 0" @click="addSearched">
          加入 {{ searchIds.length }} 首
        </el-button>
      </template>
    </el-dialog>
  </div>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { ElMessage, ElMessageBox, type UploadFile } from 'element-plus'
import api from '@/api'
import AdminPagination from '@/components/AdminPagination.vue'
import { getApiErrorMessage } from '@/utils/apiError'
import {
  decodeSongList,
  describeCandidate,
  formatBytes,
  GIB,
  MAX_LIST_BYTES,
  precacheSummary,
  qualityLabels,
  selectedTrackIds,
  storageModes,
  trackStateLabels,
  trackStateTypes,
  type AudioCacheStatus,
  type PrecacheTrack,
  type PrecacheTrackState,
  type TrackCandidate,
  type TrackListLine
} from '@/utils/audioCache'
import { createLatestRequestGate } from '@/utils/latestRequest'

const status = ref<AudioCacheStatus>()
const tracks = ref<PrecacheTrack[]>([])
const total = ref(0)
const page = ref(1)
const pageSize = ref(20)
const stateFilter = ref<PrecacheTrackState | 'all'>('all')
const loading = ref(false)
const saving = ref(false)
const checking = ref(false)
const error = ref('')

const mode = computed(() => storageModes[status.value?.storageMode ?? 'minio'])
const summary = computed(() => status.value ? precacheSummary(status.value) : { text: '', tone: 'info' as const })
const usedPercent = computed(() => status.value
  ? Math.min(100, Math.round((status.value.usedBytes / status.value.maxCacheBytes) * 100))
  : 0)
const stateLabel = (state: PrecacheTrackState) => trackStateLabels[state] ?? state
const stateType = (state: PrecacheTrackState) => trackStateTypes[state] ?? 'info'

const form = reactive({ useDefault: true, gigabytes: 4 as number | null | undefined, qualities: [] as string[], favorites: false })
const capacityMissing = computed(() => !form.useDefault && form.gigabytes == null)
const formLimit = computed(() => form.useDefault || form.gigabytes == null
  ? status.value?.defaultMaxCacheBytes ?? 0
  : Math.round(form.gigabytes * GIB))
const maxGigabytes = computed(() => {
  const current = status.value
  if (!current || current.freeDiskBytes === null) return Infinity
  const possible = Math.floor(((current.usedBytes + current.freeDiskBytes) / GIB) * 10) / 10
  // A limit saved while the disk had more room must stay as it is until someone changes it.
  return Math.max(possible, current.maxCacheBytes / GIB, current.minCacheBytes / GIB)
})
const dirty = computed(() => {
  const current = status.value
  return Boolean(current) && (
    form.useDefault !== current!.usesDefaultMaxCacheBytes ||
    (!form.useDefault && savedGigabytes(current!) !== form.gigabytes) ||
    form.favorites !== current!.precache.favorites ||
    [...form.qualities].sort().join() !== [...current!.precache.qualities].sort().join()
  )
})

function savedGigabytes(current: AudioCacheStatus): number {
  return Math.round((current.maxCacheBytes / GIB) * 10) / 10
}

function resetForm() {
  if (!status.value) return
  form.useDefault = status.value.usesDefaultMaxCacheBytes
  form.gigabytes = savedGigabytes(status.value)
  form.qualities = [...status.value.precache.qualities]
  form.favorites = status.value.precache.favorites
}

function toggleQuality(quality: string, enabled: boolean) {
  form.qualities = form.qualities.filter((item) => item !== quality).concat(enabled ? [quality] : [])
}

const gate = createLatestRequestGate()
const activePollMs = 3000
const idlePollMs = 30000
let pollTimer: number | undefined
let fastPollUntil = 0
let disposed = false

function scheduleNextPoll() {
  window.clearTimeout(pollTimer)
  if (disposed || document.hidden) return
  const active = ['checking', 'converting'].includes(status.value?.precache.state ?? '') || Date.now() < fastPollUntil
  pollTimer = window.setTimeout(() => void load(page.value, { silent: true }), active ? activePollMs : idlePollMs)
}

function handleVisibilityChange() {
  if (document.hidden) window.clearTimeout(pollTimer)
  else void load(page.value, { silent: true })
}

async function load(target = page.value, options: { silent?: boolean } = {}) {
  page.value = target
  window.clearTimeout(pollTimer)
  const request = gate.begin()
  if (!options.silent) loading.value = true
  try {
    const [nextStatus, nextTracks] = await Promise.all([
      api.get<AudioCacheStatus>('/api/admin/audio-cache'),
      api.get<{ tracks: PrecacheTrack[]; totalCount: number }>('/api/admin/audio-cache/tracks', {
        params: { page: target, pageSize: pageSize.value, state: stateFilter.value === 'all' ? undefined : stateFilter.value }
      })
    ])
    if (!gate.isLatest(request)) return
    // Background refreshes must not discard what is being edited.
    const keepForm = dirty.value
    status.value = nextStatus.data
    if (!keepForm) resetForm()
    tracks.value = nextTracks.data.tracks
    total.value = nextTracks.data.totalCount
    error.value = ''
    const lastPage = Math.max(1, Math.ceil(total.value / pageSize.value))
    if (target > lastPage) void load(lastPage, options)
  } catch (err) {
    if (gate.isLatest(request)) error.value = getApiErrorMessage(err, '无法读取音频缓存状态')
  } finally {
    if (gate.isLatest(request)) {
      loading.value = false
      scheduleNextPoll()
    }
  }
}

function followProgress(target = page.value) {
  fastPollUntil = Date.now() + 15000
  return load(target, { silent: true })
}

async function save() {
  const current = status.value
  if (!current || !dirty.value || capacityMissing.value || saving.value) return
  const limitUnchanged = !form.useDefault && !current.usesDefaultMaxCacheBytes && savedGigabytes(current) === form.gigabytes
  const limit = limitUnchanged ? current.maxCacheBytes : formLimit.value
  if (limit < current.usedBytes) {
    try {
      await ElMessageBox.confirm(
        `新容量小于当前用量 ${formatBytes(current.usedBytes)}，保存后会立即删除多出的缓存文件。原始音乐文件不受影响，需要时会重新转码。`,
        '确认缩小缓存',
        { type: 'warning', confirmButtonText: '保存并清理', cancelButtonText: '取消' }
      )
    } catch {
      return
    }
  }
  saving.value = true
  try {
    const { data } = await api.put<AudioCacheStatus>('/api/admin/audio-cache/settings', {
      maxCacheBytes: form.useDefault ? null : limit,
      precacheFavorites: form.favorites,
      precacheQualities: form.qualities
    })
    status.value = data
    resetForm()
    ElMessage.success('设置已保存')
    await followProgress(1)
  } catch (err) {
    ElMessage.error(getApiErrorMessage(err, '保存设置失败'))
  } finally {
    saving.value = false
  }
}

async function recheck() {
  checking.value = true
  try {
    await api.post('/api/admin/audio-cache/check')
    await followProgress()
  } catch (err) {
    ElMessage.error(getApiErrorMessage(err, '无法重新检查'))
  } finally {
    checking.value = false
  }
}

async function remove(track: PrecacheTrack) {
  try {
    await api.delete(`/api/admin/audio-cache/tracks/${track.trackId}`)
    ElMessage.success(track.favoriteCount > 0 ? '已移出列表，因有用户收藏仍会预缓存' : '已移出列表')
    await followProgress()
  } catch (err) {
    ElMessage.error(getApiErrorMessage(err, '移出失败'))
  }
}

async function clearList() {
  try {
    await ElMessageBox.confirm(
      '将移除列表中的全部歌曲。收藏歌曲的预缓存不受影响，已转码的文件会保留到空间不足时再清理。',
      '清空预缓存列表',
      { type: 'warning', confirmButtonText: '清空', cancelButtonText: '取消' }
    )
  } catch {
    return
  }
  try {
    await api.delete('/api/admin/audio-cache/tracks')
    ElMessage.success('列表已清空')
    await followProgress(1)
  } catch (err) {
    ElMessage.error(getApiErrorMessage(err, '清空失败'))
  }
}

const uploadVisible = ref(false)
const uploading = ref(false)
const uploadError = ref('')
const listText = ref('')
const listFileName = ref('')
const lines = ref<TrackListLine[] | null>(null)
const choices = reactive<Record<number, string | undefined>>({})
const linePage = ref(1)
const linePageSize = ref(50)
// What needs a decision comes first.
const lineOrder = { ambiguous: 0, unmatched: 1, matched: 2 }
const orderedLines = computed(() => [...(lines.value ?? [])].sort((a, b) =>
  lineOrder[a.state] - lineOrder[b.state] || a.line - b.line))
const shownLines = computed(() =>
  orderedLines.value.slice((linePage.value - 1) * linePageSize.value, linePage.value * linePageSize.value))
const selectedIds = computed(() => selectedTrackIds(lines.value ?? [], choices))
const countLines = (state: TrackListLine['state']) => lines.value?.filter((line) => line.state === state).length ?? 0

function openUpload() {
  uploadVisible.value = true
}

function resetUpload() {
  uploadError.value = ''
  listText.value = ''
  listFileName.value = ''
  lines.value = null
}

async function readFile(file: UploadFile) {
  uploadError.value = ''
  if (!file.raw) return
  if (file.raw.size > MAX_LIST_BYTES) {
    uploadError.value = '歌单文件不能超过 2 MB。'
    return
  }
  try {
    listText.value = decodeSongList(new Uint8Array(await file.raw.arrayBuffer()))
    listFileName.value = file.name
  } catch {
    uploadError.value = '无法读取该文件。'
  }
}

async function match() {
  uploading.value = true
  uploadError.value = ''
  try {
    const { data } = await api.post<{ lines: TrackListLine[] }>('/api/admin/audio-cache/match', {
      text: listText.value,
      fileName: listFileName.value || null
    })
    for (const key of Object.keys(choices)) delete choices[Number(key)]
    linePage.value = 1
    lines.value = data.lines
  } catch (err) {
    uploadError.value = getApiErrorMessage(err, '匹配歌单失败')
  } finally {
    uploading.value = false
  }
}

async function add(ids: string[]): Promise<boolean> {
  uploading.value = true
  try {
    const { data } = await api.post<{ added: number; alreadyListed: number }>('/api/admin/audio-cache/tracks', { ids })
    ElMessage.success(data.alreadyListed > 0
      ? `已加入 ${data.added} 首，另有 ${data.alreadyListed} 首已在列表中`
      : `已加入 ${data.added} 首`)
    void followProgress(1)
    return true
  } catch (err) {
    ElMessage.error(getApiErrorMessage(err, '加入列表失败'))
    return false
  } finally {
    uploading.value = false
  }
}

async function addMatched() {
  if (await add(selectedIds.value)) uploadVisible.value = false
}

const searchVisible = ref(false)
const searching = ref(false)
const searchIds = ref<string[]>([])
const searchResults = ref<TrackCandidate[]>([])
const searchPicked = new Map<string, TrackCandidate>()
const searchGate = createLatestRequestGate()
let searchTimer: number | undefined
// Picked songs stay listed, or their names would turn into IDs after the next search.
const searchOptions = computed(() => {
  for (const track of searchResults.value) searchPicked.set(track.id, track)
  const picked = searchIds.value.map((id) => searchPicked.get(id)).filter((track) => track !== undefined)
  return [...picked, ...searchResults.value.filter((track) => !searchIds.value.includes(track.id))]
})

function openSearch() {
  searchIds.value = []
  searchResults.value = []
  searchVisible.value = true
}

function search(query: string) {
  window.clearTimeout(searchTimer)
  const request = searchGate.begin()
  if (!query.trim()) {
    searchResults.value = []
    searching.value = false
    return
  }
  searching.value = true
  searchTimer = window.setTimeout(async () => {
    try {
      const { data } = await api.get<{
        tracks: { id: string; title: string; artist?: { name: string } | null; album?: { title: string } | null }[]
      }>('/api/tracks', { params: { search: query.trim(), pageSize: 20 } })
      if (!searchGate.isLatest(request)) return
      searchResults.value = data.tracks.map((track) => ({
        id: track.id, title: track.title, artist: track.artist?.name ?? null, album: track.album?.title ?? null
      }))
    } catch (err) {
      if (searchGate.isLatest(request)) ElMessage.error(getApiErrorMessage(err, '搜索失败'))
    } finally {
      if (searchGate.isLatest(request)) searching.value = false
    }
  }, 300)
}

async function addSearched() {
  if (await add(searchIds.value)) searchVisible.value = false
}

onMounted(() => {
  document.addEventListener('visibilitychange', handleVisibilityChange)
  void load()
})

onBeforeUnmount(() => {
  disposed = true
  window.clearTimeout(pollTimer)
  window.clearTimeout(searchTimer)
  document.removeEventListener('visibilitychange', handleVisibilityChange)
  gate.invalidate()
  searchGate.invalidate()
})
</script>

<style scoped>
.audio-cache-page {
  display: grid;
  gap: 16px;
  animation: adminViewFadeIn 0.35s ease;
}

.audio-cache-page .page-header,
.audio-cache-page p {
  margin: 0;
}

.page-actions,
.field-row,
.source-tags {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
}

.page-actions .el-button,
.field-row .el-button {
  margin-left: 0;
}

.cache-panel {
  display: grid;
  /* Lets the table scroll sideways instead of widening the page. */
  grid-template-columns: minmax(0, 1fr);
  gap: 14px;
  padding: 20px;
}

.panel-head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}

.panel-head h2 {
  margin: 0;
  font-size: 16px;
}

.hint {
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.6;
}

.el-form-item .hint {
  flex-basis: 100%;
}

.form-error {
  color: var(--text-danger);
  font-size: 13px;
}

.usage-line {
  color: var(--text-secondary);
  font-variant-numeric: tabular-nums;
}

.usage-line strong {
  color: var(--text-primary);
  font-size: 24px;
}

.usage-line span {
  margin-left: 12px;
  font-size: 13px;
}

.usage-bar {
  height: 8px;
  overflow: hidden;
  background: var(--bg-progress-track);
  border-radius: 999px;
}

.usage-bar span {
  display: block;
  height: 100%;
  background: var(--primary-gradient);
  border-radius: inherit;
}

.state-filter {
  width: 200px;
}

.track-cell {
  display: grid;
  overflow-wrap: anywhere;
}

.track-cell span {
  color: var(--text-secondary);
  font-size: 12px;
}

.upload-row,
.match-table {
  margin: 12px 0;
}

.search-select {
  width: 100%;
}
</style>
