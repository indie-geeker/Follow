<template>
  <div class="tracks-view admin-list-page" :class="{ 'has-player': currentTrack }">
    <div class="page-header">
      <div class="header-left">
        <p class="page-subtitle">整理曲目、补充封面与歌词，让每一首音乐都有归属。</p>
      </div>
      <div class="upload-actions">
        <el-button v-if="capabilities.direct" type="primary" :icon="FolderOpened" @click="router.push({ name: 'LibrarySync' })">
          同步音乐库
        </el-button>
        <el-button v-else-if="capabilities.canScanImport || capabilities.canUpload" :icon="FolderOpened"
          @click="router.push({ name: capabilities.canScanImport ? 'MusicImportCreate' : 'MusicImportFolderUpload' })">
          批量导入音乐
        </el-button>
        <el-upload id="single-track-upload"
          v-if="capabilities.canUpload"
          :before-upload="beforeSingleTrackUpload"
          :http-request="uploadTrack"
          :on-success="handleUploadSuccess"
          :on-error="handleUploadError"
          :disabled="uploadingTrack"
          title="上传后先分析，再进入复核"
          :show-file-list="false"
          accept=".mp3,.flac,.wav,.m4a,.aac,.ogg,.opus,.aiff,.aif"
        >
          <el-button type="primary" :icon="Upload" :loading="uploadingTrack" class="upload-btn">
            {{ uploadingTrack ? '上传中…' : '上传单曲并复核' }}
          </el-button>
        </el-upload>
      </div>
    </div>

    <el-card class="content-card admin-list-card">
      <form class="track-toolbar" @submit.prevent="trackBrowser.search()">
        <el-input
          v-model="filters.search"
          placeholder="搜索曲目或艺术家"
          aria-label="搜索曲目或艺术家"
          clearable
          :prefix-icon="Search"
          @clear="trackBrowser.search()"
        />
        <el-select
          v-model="filters.artistId"
          filterable
          clearable
          placeholder="全部艺术家"
          aria-label="按艺术家筛选"
          :loading="filtersLoading"
          @change="trackBrowser.search()"
        >
          <el-option
            v-for="artist in artists"
            :key="artist.id"
            :label="artist.name"
            :value="artist.id"
          />
        </el-select>
        <el-select
          v-model="filters.albumId"
          filterable
          clearable
          placeholder="全部专辑"
          aria-label="按专辑筛选"
          :loading="filtersLoading"
          @change="trackBrowser.search()"
        >
          <el-option
            v-for="album in albums"
            :key="album.id"
            :label="album.title"
            :value="album.id"
          />
        </el-select>
        <el-button native-type="submit" type="primary" :loading="loading">搜索</el-button>
        <el-button native-type="button" @click="resetFilters">重置</el-button>
      </form>
      <div v-if="capabilities.direct" class="direct-filter-bar">
        <el-radio-group v-model="missingFilter" size="small" aria-label="按文件状态筛选" @change="applyMissingFilter">
          <el-radio-button value="active">仅正常曲目</el-radio-button>
          <el-radio-button value="onlyMissing">仅缺失曲目</el-radio-button>
          <el-radio-button value="all">全部曲目</el-radio-button>
        </el-radio-group>
        <el-button
          v-if="missingFilter !== 'active'"
          type="danger"
          plain
          size="small"
          :loading="purgingMissing"
          :disabled="missingTotal === 0"
          @click="purgeMissingTracks"
        >
          清理全部缺失曲目{{ missingTotal === undefined ? '' : `（${missingTotal.toLocaleString('zh-CN')}）` }}
        </el-button>
      </div>
      <div v-if="filtersError" class="list-notice" role="alert">
        <span>{{ filtersError }}</span>
        <el-button text @click="loadFilterOptions">重试</el-button>
      </div>
      <div class="result-summary" role="status" aria-live="polite">
        <span>{{
          loading
            ? '正在查找音乐…'
            : error
              ? '暂时无法显示结果'
              : `共 ${pagination.total.toLocaleString('zh-CN')} 首曲目`
        }}</span>
        <div>
          <el-button v-if="capabilities.lrcLib" text :loading="backfillingLyrics" @click="backfillLyrics">补全缺失歌词</el-button>
          <el-button text :loading="loading" @click="loadTracks()">刷新</el-button>
        </div>
      </div>
      <div v-if="error" class="list-notice" role="alert">
        <span>{{ error }}</span>
        <el-button @click="loadTracks()">重新加载</el-button>
      </div>
      <div v-else v-loading="loading" class="track-results" :aria-busy="loading">
        <el-table
          height="100%"
          :data="tracks"
          :empty-text="emptyTracksText"
          class="custom-table desktop-tracks"
        >
          <el-table-column label="曲目" min-width="270">
            <template #default="{ row }">
              <div class="track-identity">
                <el-image
                  v-if="toCoverProxyUrl(row.coverUrl)"
                  :src="toCoverProxyUrl(row.coverUrl)"
                  :preview-src-list="[toCoverProxyUrl(row.coverUrl)]"
                  :preview-teleported="true"
                  lazy
                  fit="cover"
                  class="track-cover"
                />
                <div v-else class="cover-placeholder">
                  <el-icon><Picture /></el-icon>
                </div>
                <span class="track-title">
                  {{ row.title }}
                  <el-tag v-if="row.missingSince" size="small" type="warning">文件缺失</el-tag>
                  <el-tag v-if="row.metadataLocked" size="small" type="info" title="已手工锁定元数据，增量同步不会覆盖">已锁</el-tag>
                </span>
              </div>
            </template>
          </el-table-column>
          <el-table-column label="艺术家" min-width="130">
            <template #default="{ row }">{{ row.artist?.name || '未知艺术家' }}</template>
          </el-table-column>
          <el-table-column label="专辑" min-width="140" show-overflow-tooltip>
            <template #default="{ row }">{{ row.album?.title || '未归属专辑' }}</template>
          </el-table-column>
          <el-table-column label="时长" width="80">
            <template #default="{ row }">
              <span class="duration">{{ formatDuration(row.durationSeconds) }}</span>
            </template>
          </el-table-column>
          <el-table-column label="格式" width="80">
            <template #default="{ row }">
              <el-tag size="small">{{ row.format || '未知' }}</el-tag>
            </template>
          </el-table-column>
          <el-table-column label="歌词" width="96">
            <template #default="{ row }">
              <el-tag
                :type="getLyricsBadge(row).type"
                :title="getLyricsBadge(row).title"
                size="small"
              >
                {{ getLyricsBadge(row).label }}
              </el-tag>
            </template>
          </el-table-column>
          <el-table-column label="操作" width="154" fixed="right">
            <template #default="{ row }">
              <TrackActions
                :track="row"
                @play="playTrack(row)"
                @edit="editTrack(row)"
                @lyrics="viewLyrics(row)"
                @delete="deleteTrack(row.id)"
              />
            </template>
          </el-table-column>
        </el-table>
        <div class="mobile-tracks">
          <article v-for="track in tracks" :key="track.id" class="mobile-track">
            <div class="track-identity">
              <el-image
                v-if="toCoverProxyUrl(track.coverUrl)"
                :src="toCoverProxyUrl(track.coverUrl)"
                lazy
                fit="cover"
                class="track-cover"
              />
              <div v-else class="cover-placeholder">
                <el-icon><Picture /></el-icon>
              </div>
              <div class="mobile-track-copy">
                <strong>
                  {{ track.title }}
                  <el-tag v-if="track.missingSince" size="small" type="warning">文件缺失</el-tag>
                  <el-tag v-if="track.metadataLocked" size="small" type="info">已锁</el-tag>
                </strong>
                <span>
                  {{ track.artist?.name || '未知艺术家' }} ·
                  {{ track.album?.title || '未归属专辑' }}
                </span>
              </div>
            </div>
            <div class="mobile-track-footer">
              <span class="track-meta">
                {{ track.format || '未知格式' }} · {{ formatDuration(track.durationSeconds) }} ·
                {{ getLyricsBadge(track).label }}
              </span>
              <TrackActions
                :track="track"
                @play="playTrack(track)"
                @edit="editTrack(track)"
                @lyrics="viewLyrics(track)"
                @delete="deleteTrack(track.id)"
              />
            </div>
          </article>
          <div v-if="!loading && tracks.length === 0" class="track-empty">
            {{ emptyTracksText }}
          </div>
        </div>
      </div>
      <AdminPagination
        v-if="!error"
        v-model:current-page="pagination.page"
        v-model:page-size="pagination.pageSize"
        :total="pagination.total"
        @current-change="loadTracks"
        @size-change="handlePageSizeChange"
      />
    </el-card>

    <TrackAudioPlayer
      ref="playerRef"
      :track="currentTrack"
      :stream-url="streamUrl"
      :transcoding-available="capabilities.transcodingAvailable"
      :quality="playbackQuality"
      @quality-change="changePlaybackQuality"
      @ended="onAudioEnded"
      @error="handlePlaybackError"
      @close="stopPlayback"
    />

    <TrackEditDialog
      v-model:visible="editDialogVisible"
      :form="editForm"
      :artists="artists"
      :albums="albums"
      :all-tags="allTags"
      :filters-loading="filtersLoading"
      :loading-tags="loadingTags"
      :track-tags-loading="trackTagsLoading"
      :track-tags-error="trackTagsError"
      :title-error="titleError"
      :saving="saving"
      @save="saveTrack"
      @asset-updated="handleAssetUpdated"
      @metadata-unlocked="handleMetadataUnlocked"
      @clear-title-error="titleError = ''"
    />

    <TrackLyricsDialog
      v-model:visible="lyricsDialogVisible"
      :loading="lyricsLoading"
      :lyrics="currentLyrics"
      :error="lyricsError"
      :can-retry="Boolean(lyricsTrack)"
      :track="lyricsTrack"
      @changed="handleLyricsChanged"
      @retry="retryViewLyrics"
      @closed="closeLyricsDialog"
    />
  </div>
</template>

<script setup lang="ts">
import { computed, ref, reactive, onBeforeUnmount, onMounted, nextTick, toRefs, watch } from 'vue'
import { isAxiosError } from 'axios'
import { useRoute, useRouter } from 'vue-router'
import { useCapabilitiesStore } from '@/stores/capabilities'
import { ElMessage, ElMessageBox } from 'element-plus'
import type { UploadRequestHandler } from 'element-plus/es/components/upload/src/upload'
import { Upload, Search, Picture, FolderOpened } from '@element-plus/icons-vue'
import api, { refreshSession } from '@/api'
import { createMusicImportUpload } from '@/api/upload'
import AdminPagination from '@/components/AdminPagination.vue'
import TrackActions from '@/components/TrackActions.vue'
import TrackAudioPlayer from '@/components/tracks/TrackAudioPlayer.vue'
import TrackEditDialog from '@/components/tracks/TrackEditDialog.vue'
import TrackLyricsDialog from '@/components/tracks/TrackLyricsDialog.vue'
import type {
  AlbumRef,
  ArtistRef,
  Tag,
  Track,
  TrackEditForm,
  TrackPageResponse
} from '@/types/music'
import type { MusicImportUploadAccepted } from '@/types/musicImport'
import { createTrackBrowser } from '@/utils/trackBrowser'
import { createLatestRequestGate } from '@/utils/latestRequest'
import { getApiErrorMessage } from '@/utils/apiError'
import { normalizeCoverObjectKey, toCoverProxyUrl } from '@/utils/coverUrl'
import { isConfirmDismissed } from '@/utils/confirm'
import { formatDuration } from '@/utils/formatters'
import { describePurgeResult, type PurgeResult } from '@/utils/librarySync'

const route = useRoute()
const router = useRouter()
const capabilities = useCapabilitiesStore()
const trackBrowser = createTrackBrowser(
  async (params) => (await api.get<TrackPageResponse>('/api/tracks', { params })).data
)
const pagination = trackBrowser.state
const { loading, tracks, error } = toRefs(pagination)
const filters = trackBrowser.filters
const missingFilter = ref<'active' | 'onlyMissing' | 'all'>('active')
const purgingMissing = ref(false)
const artists = ref<ArtistRef[]>([])
const albums = ref<AlbumRef[]>([])
const filtersLoading = ref(false)
const filtersError = ref('')
const saving = ref(false)
const uploadingTrack = ref(false)
const titleError = ref('')
const trackTagsLoading = ref(false)
const trackTagsError = ref('')
let editRequest = 0

const emptyTracksText = computed(() =>
  capabilities.direct
    ? '没有找到匹配的曲目，可重置筛选或前往曲库同步'
    : '没有找到匹配的曲目，可重置筛选或上传音乐'
)

const missingTotal = ref<number>()

/** The purge covers the whole library, so its count must not follow the current filters. */
async function loadMissingTotal() {
  if (!capabilities.direct) return
  try {
    const { data } = await api.get<{ missingTracks: number }>('/api/admin/library/sync/status')
    missingTotal.value = data.missingTracks
  } catch {
    missingTotal.value = undefined
  }
}

watch(missingFilter, (value) => {
  if (value !== 'active') void loadMissingTotal()
}, { immediate: true })

function applyMissingFilter() {
  filters.onlyMissing = missingFilter.value === 'onlyMissing'
  filters.includeMissing = missingFilter.value === 'all'
  void trackBrowser.search()
}

function resetFilters() {
  missingFilter.value = 'active'
  if (Object.keys(route.query).length > 0) {
    void router.replace({ query: {} })
  }
  void trackBrowser.reset()
}

async function purgeMissingTracks() {
  if (purgingMissing.value) return
  await loadMissingTotal()
  const scope = missingTotal.value === undefined
    ? '曲库中所有缺失曲目'
    : `曲库中全部 ${missingTotal.value.toLocaleString('zh-CN')} 首缺失曲目`
  try {
    await ElMessageBox.confirm(
      `将永久删除${scope}的索引，不受当前搜索和筛选影响。相关收藏、播放列表条目和播放记录也会一并删除且无法恢复。清理前会逐一检查硬盘，文件仍在的曲目会保留；不会修改硬盘文件。`,
      '清理全部缺失曲目',
      { type: 'warning', confirmButtonText: '确认清理', cancelButtonText: '取消' }
    )
  } catch {
    return
  }

  purgingMissing.value = true
  try {
    const { data } = await api.delete<PurgeResult>('/api/admin/library/missing-tracks')
    ElMessage({ type: data.keptCount ? 'warning' : 'success', message: describePurgeResult(data) })
    void loadMissingTotal()
    if (currentTrack.value?.missingSince) {
      stopPlayback()
    }
    await loadTracks(1)
  } catch (err) {
    ElMessage.error(getApiErrorMessage(err, '清理缺失曲目失败'))
  } finally {
    purgingMissing.value = false
  }
}

async function loadFilterOptions() {
  filtersLoading.value = true
  filtersError.value = ''
  try {
    const [artistResponse, albumResponse] = await Promise.all([
      api.get<ArtistRef[]>('/api/artists'),
      api.get<AlbumRef[]>('/api/albums')
    ])
    artists.value = artistResponse.data
    albums.value = albumResponse.data
  } catch {
    filtersError.value = '筛选选项暂时不可用，仍可输入关键词搜索。'
  } finally {
    filtersLoading.value = false
  }
}

// Audio player state
const currentTrack = ref<Track | null>(null)
const playerRef = ref<InstanceType<typeof TrackAudioPlayer> | null>(null)
const streamUrl = ref('')
const playbackQuality = ref<'original' | 'medium'>('original')
const playbackRefreshAttempted = ref(false)
const playbackTranscodeFallbackAttempted = ref(false)
let playbackGeneration = 0

const editDialogVisible = ref(false)
const editForm = reactive<TrackEditForm>({
  id: '',
  title: '',
  artistId: '',
  albumId: '',
  coverUrl: '',
  lyricsUrl: '',
  tagIds: [],
  metadataLocked: false,
  externalLyrics: false,
  lyricsInstrumental: false
})

// Lyrics view state
const lyricsDialogVisible = ref(false)
const currentLyrics = ref('')
const lyricsLoading = ref(false)
const lyricsError = ref('')
const lyricsTrack = ref<Track | null>(null)
const lyricsRequestGate = createLatestRequestGate()
const backfillingLyrics = ref(false)

async function backfillLyrics() {
  backfillingLyrics.value = true
  try {
    const { data } = await api.post<{ matched: number; processed?: number; remaining?: number }>('/api/admin/tracks/lyrics/backfill', undefined, { timeout: 120_000 })
    const processed = data.processed ?? data.matched
    const remaining = data.remaining ?? 0
    if (processed === 0) {
      ElMessage.info('当前没有待补全歌词的曲目')
    } else if (remaining > 0) {
      ElMessage.success(`本批扫描 ${processed} 首，匹配 ${data.matched} 首，剩余 ${remaining} 首可再次点击补全`)
    } else {
      ElMessage.success(`本批扫描 ${processed} 首，匹配 ${data.matched} 首，已全部处理完成`)
    }
    await loadTracks()
  } catch (err) {
    ElMessage.error(getApiErrorMessage(err, '补全歌词失败'))
  } finally {
    backfillingLyrics.value = false
  }
}

// Tags state
const allTags = ref<Tag[]>([])
const loadingTags = ref(false)

const MAX_SINGLE_UPLOAD_BYTES = 500 * 1024 * 1024

function beforeSingleTrackUpload(rawFile: File): boolean {
  if (rawFile.size > MAX_SINGLE_UPLOAD_BYTES) {
    ElMessage.warning('单曲直传上限为 500 MB，更大的无损音频请使用“上传电脑文件夹”分片上传。')
    return false
  }
  return true
}

const rawUploadTrack = createMusicImportUpload()
const uploadTrack: UploadRequestHandler = async (options) => {
  uploadingTrack.value = true
  try {
    return await rawUploadTrack(options)
  } finally {
    uploadingTrack.value = false
  }
}

function getLyricsBadge(track: Track): { label: string; type: 'success' | 'info'; title?: string } {
  if (track.lyricsInstrumental) {
    return { label: '纯音乐', type: 'info', title: '已标记为纯音乐' }
  }
  if (track.lyricsUrl) {
    return { label: '已有歌词', type: 'success' }
  }
  if (track.externalLyrics) {
    return { label: '旁车检测', type: 'info', title: '直读模式播放时自动读取同目录 .lrc 歌词' }
  }
  return { label: '待补充', type: 'info' }
}

function loadTracks(page = pagination.page) {
  return trackBrowser.load(page)
}

function handlePageSizeChange(size: number) {
  pagination.pageSize = size
  void loadTracks(1)
}

function handleUploadSuccess(accepted: MusicImportUploadAccepted) {
  ElMessage.success('已提交分析，尚未入库')
  void router.push({ name: 'MusicImportDetail', params: { jobId: accepted.batchId } })
}

function handleUploadError(error: unknown) {
  ElMessage.error(getApiErrorMessage(error, '提交分析失败'))
}

function buildPlaybackStreamUrl(trackId: string, quality: 'original' | 'medium'): string {
  return quality === 'medium' && capabilities.transcodingAvailable
    ? `/api/tracks/${trackId}/stream?quality=medium`
    : `/api/tracks/${trackId}/stream`
}

function shouldPreferTranscodedPreview(format?: string): boolean {
  if (!capabilities.transcodingAvailable || !format || typeof document === 'undefined') return false
  const probe = document.createElement('audio')
  const normalized = format.trim().toLowerCase().replace(/^\./, '')
  const mimeByFormat: Record<string, string> = {
    ogg: 'audio/ogg; codecs="vorbis"',
    opus: 'audio/ogg; codecs="opus"',
    flac: 'audio/flac',
    aiff: 'audio/aiff',
    aif: 'audio/aiff'
  }
  const mime = mimeByFormat[normalized]
  return Boolean(mime && probe.canPlayType(mime) === '')
}

async function playTrack(track: Track) {
  stopPlayback()
  const gen = ++playbackGeneration
  currentTrack.value = track
  playbackQuality.value = shouldPreferTranscodedPreview(track.format) ? 'medium' : 'original'
  playbackRefreshAttempted.value = false
  playbackTranscodeFallbackAttempted.value = false
  streamUrl.value = `/api/tracks/${track.id}/stream`
  if (playbackQuality.value === 'medium' && capabilities.transcodingAvailable) {
    streamUrl.value = `${streamUrl.value}?quality=medium`
  }

  await nextTick()
  if (gen !== playbackGeneration) return
  await playerRef.value?.reloadWithUrl(streamUrl.value)
}

async function changePlaybackQuality(quality: 'original' | 'medium') {
  if (!currentTrack.value || playbackQuality.value === quality) return
  const gen = ++playbackGeneration
  playbackQuality.value = quality
  playbackRefreshAttempted.value = false
  playbackTranscodeFallbackAttempted.value = quality === 'medium'
  const nextUrl = buildPlaybackStreamUrl(currentTrack.value.id, quality)
  streamUrl.value = nextUrl
  await nextTick()
  if (gen !== playbackGeneration) return
  await playerRef.value?.reloadWithUrl(nextUrl)
}

function stopPlayback() {
  playbackGeneration += 1
  streamUrl.value = ''
  playerRef.value?.stopAndClear()
  playbackRefreshAttempted.value = false
  playbackTranscodeFallbackAttempted.value = false
  currentTrack.value = null
}

async function handlePlaybackError() {
  const gen = playbackGeneration
  if (!streamUrl.value || !currentTrack.value) return

  if (!playbackRefreshAttempted.value) {
    playbackRefreshAttempted.value = true
    const failedUrl = streamUrl.value
    try {
      await refreshSession()
      if (gen !== playbackGeneration || streamUrl.value !== failedUrl) return

      await playerRef.value?.reloadWithUrl(failedUrl)
      return
    } catch {
      if (gen !== playbackGeneration) return
      // Fall through to transcode fallback or failure message.
    }
  }

  if (
    playbackQuality.value === 'original' &&
    capabilities.transcodingAvailable &&
    !playbackTranscodeFallbackAttempted.value &&
    currentTrack.value
  ) {
    playbackTranscodeFallbackAttempted.value = true
    playbackQuality.value = 'medium'
    const fallbackUrl = buildPlaybackStreamUrl(currentTrack.value.id, 'medium')
    streamUrl.value = fallbackUrl
    ElMessage.info('浏览器暂不支持原格式直接解码，已自动切换为 192k 兼容流试听')
    await nextTick()
    if (gen !== playbackGeneration) return
    await playerRef.value?.reloadWithUrl(fallbackUrl)
    return
  }

  if (gen !== playbackGeneration) return
  ElMessage.error('加载音频失败')
  stopPlayback()
}

function onAudioEnded() {
  // Optionally play next track or just stop
}

async function editTrack(track: Track) {
  const request = ++editRequest
  titleError.value = ''
  trackTagsError.value = ''
  trackTagsLoading.value = true
  editForm.id = track.id
  editForm.title = track.title
  editForm.artistId = track.artist?.id || ''
  editForm.albumId = track.album?.id || ''
  editForm.coverUrl = normalizeCoverObjectKey(track.coverUrl) ?? ''
  editForm.lyricsUrl = track.lyricsUrl || ''
  editForm.tagIds = []
  editForm.metadataLocked = Boolean(track.metadataLocked)
  editForm.externalLyrics = Boolean(track.externalLyrics)
  editForm.lyricsInstrumental = Boolean(track.lyricsInstrumental)
  editDialogVisible.value = true

  if (allTags.value.length === 0) {
    loadingTags.value = true
    try {
      const response = await api.get<Tag[]>('/api/tags')
      allTags.value = response.data
    } catch {
      if (request === editRequest) {
        trackTagsError.value = '标签列表加载失败，请重试后再保存'
        trackTagsLoading.value = false
      }
      return
    } finally {
      loadingTags.value = false
    }
  }

  if (request !== editRequest) return

  try {
    const response = await api.get<Array<{ id: string }>>(`/api/tracks/${track.id}/tags`)
    if (request === editRequest) editForm.tagIds = response.data.map((t) => t.id)
  } catch {
    if (request === editRequest) trackTagsError.value = '标签加载失败，请关闭后重新打开编辑。'
  } finally {
    if (request === editRequest) trackTagsLoading.value = false
  }
}

async function viewLyrics(track: Track) {
  const token = lyricsRequestGate.begin()
  lyricsTrack.value = track
  lyricsDialogVisible.value = true
  lyricsLoading.value = true
  lyricsError.value = ''
  currentLyrics.value = ''

  try {
    const response = await api.get<string>(`/api/tracks/${track.id}/lyrics`, {
      responseType: 'text'
    })
    if (!lyricsRequestGate.isLatest(token)) return
    currentLyrics.value = typeof response.data === 'string' ? response.data : ''
  } catch (err: unknown) {
    if (!lyricsRequestGate.isLatest(token)) return
    if (!isAxiosError(err) || err.response?.status !== 404)
      lyricsError.value = getApiErrorMessage(err, '获取歌词失败，请稍后重试。')
  } finally {
    if (lyricsRequestGate.isLatest(token)) lyricsLoading.value = false
  }
}

function retryViewLyrics() {
  if (lyricsTrack.value) {
    void viewLyrics(lyricsTrack.value)
  }
}

function closeLyricsDialog() {
  lyricsRequestGate.invalidate()
  lyricsLoading.value = false
  lyricsError.value = ''
  currentLyrics.value = ''
  lyricsTrack.value = null
}

async function handleAssetUpdated() {
  if (currentTrack.value && currentTrack.value.id === editForm.id) {
    const updatedCoverUrl = normalizeCoverObjectKey(editForm.coverUrl) ?? null
    currentTrack.value = {
      ...currentTrack.value,
      coverUrl: updatedCoverUrl,
      lyricsUrl: editForm.lyricsUrl || null,
      lyricsInstrumental: editForm.lyricsInstrumental
    }
  }
  await loadTracks()
}

async function handleMetadataUnlocked() {
  editForm.metadataLocked = false
  await loadTracks()
}

async function handleLyricsChanged() {
  const activeId = lyricsTrack.value?.id
  if (activeId) {
    try {
      const response = await api.get<Track>(`/api/tracks/${activeId}`)
      if (lyricsTrack.value?.id === activeId) {
        lyricsTrack.value = response.data
      }
    } catch {
      // Fall back to refreshing lyrics and table even if single-track refresh failed.
    }
    if (lyricsTrack.value?.id === activeId) {
      void viewLyrics(lyricsTrack.value)
    }
  }
  void loadTracks()
}

async function saveTrack() {
  if (saving.value || trackTagsLoading.value || trackTagsError.value) return
  if (!editForm.title.trim()) {
    titleError.value = '请输入曲目标题'
    return
  }
  saving.value = true
  let metadataSaved = false
  try {
    const trimmedTitle = editForm.title.trim()
    await api.put(`/api/tracks/${editForm.id}`, {
      title: trimmedTitle,
      artistId: editForm.artistId || null,
      albumId: editForm.albumId || null
    })
    metadataSaved = true

    await api.put(`/api/tracks/${editForm.id}/tags`, {
      tagIds: editForm.tagIds
    })

    if (currentTrack.value?.id === editForm.id) {
      const nextArtist = artists.value.find(a => a.id === editForm.artistId) ?? null
      const nextAlbum = albums.value.find(a => a.id === editForm.albumId) ?? null
      const nextCoverUrl = normalizeCoverObjectKey(editForm.coverUrl) ?? currentTrack.value.coverUrl
      currentTrack.value = {
        ...currentTrack.value,
        title: trimmedTitle,
        artist: nextArtist ? { id: nextArtist.id, name: nextArtist.name } : null,
        album: nextAlbum ? { id: nextAlbum.id, title: nextAlbum.title } : null,
        coverUrl: nextCoverUrl
      }
    }

    ElMessage.success('保存成功')
    editDialogVisible.value = false
    void loadTracks()
  } catch (err) {
    if (metadataSaved) {
      ElMessage.error(getApiErrorMessage(err, '基础信息已保存，但标签更新失败，请重试。'))
      void loadTracks()
    } else {
      ElMessage.error(getApiErrorMessage(err, '保存失败，请重试。'))
    }
  } finally {
    saving.value = false
  }
}

async function deleteTrack(id: string) {
  try {
    const confirmText = capabilities.direct
      ? '直读模式仅删除已缺失曲目的索引记录，不会修改硬盘上的音频文件。确定删除？'
      : '确定删除此曲目？'
    await ElMessageBox.confirm(confirmText, '确认', { type: 'warning' })
    await api.delete(`/api/tracks/${id}`)
    if (currentTrack.value?.id === id) {
      stopPlayback()
    }
    ElMessage.success('删除成功')
    void loadTracks(
      tracks.value.length === 1 && pagination.page > 1 ? pagination.page - 1 : pagination.page
    )
  } catch (error: unknown) {
    if (!isConfirmDismissed(error)) {
      ElMessage.error(getApiErrorMessage(error, '删除失败'))
    }
  }
}

function applyRouteQueryFilters() {
  if (typeof route.query.search === 'string') {
    filters.search = route.query.search
  }
  if (typeof route.query.artistId === 'string') {
    filters.artistId = route.query.artistId
  }
  if (typeof route.query.albumId === 'string') {
    filters.albumId = route.query.albumId
  }
  if (capabilities.direct) {
    if (route.query.missing === 'only') {
      missingFilter.value = 'onlyMissing'
      filters.onlyMissing = true
      filters.includeMissing = false
    } else if (route.query.missing === 'all') {
      missingFilter.value = 'all'
      filters.onlyMissing = false
      filters.includeMissing = true
    }
  }
}

onMounted(() => {
  applyRouteQueryFilters()
  // search() applies the filters taken from the link; load() would send none of them.
  void trackBrowser.search()
  void loadFilterOptions()
})

onBeforeUnmount(() => {
  stopPlayback()
  trackBrowser.dispose()
  lyricsRequestGate.invalidate()
  editRequest++
})
</script>

<style scoped>
.upload-btn {
  padding: 12px 24px;
  font-weight: 600;
}

.upload-actions {
  display: flex;
  align-items: center;
  gap: 10px;
}

.upload-actions .el-button {
  min-height: 40px;
  margin: 0;
}

.custom-table {
  border-radius: var(--radius-md);
}

.track-cover {
  width: 50px;
  height: 50px;
  border-radius: 8px;
  object-fit: cover;
}

.cover-placeholder {
  width: 50px;
  height: 50px;
  border-radius: 8px;
  background: var(--bg-placeholder);
  border: 1px solid var(--border-subtle);
  display: flex;
  align-items: center;
  justify-content: center;
  color: var(--text-muted);
  font-size: 20px;
}

.track-title {
  font-weight: 600;
  color: var(--text-primary);
  overflow-wrap: anywhere;
}

.duration {
  font-family: 'SF Mono', monospace;
  color: var(--text-secondary);
  font-size: 13px;
  font-variant-numeric: tabular-nums;
}

.track-toolbar {
  display: grid;
  grid-template-columns: minmax(200px, 2fr) minmax(150px, 1fr) minmax(150px, 1fr) auto auto;
  gap: 12px;
  padding: 20px;
  border-bottom: 1px solid var(--border-subtle);
}

.track-toolbar .el-button {
  margin: 0;
  min-height: 40px;
}

.direct-filter-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 12px;
  padding: 10px 20px 0;
}

.result-summary,
.list-notice {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 10px 20px;
  color: var(--text-secondary);
  font-size: 14px;
}

.list-notice {
  background: var(--bg-notice-danger);
  color: var(--text-danger);
}

.track-results {
  min-height: 0;
}

.track-identity {
  display: flex;
  gap: 12px;
  align-items: center;
  min-width: 0;
}

.track-cover,
.cover-placeholder {
  flex-shrink: 0;
}

.mobile-tracks {
  display: none;
}

.has-player {
  padding-bottom: 120px;
}

@media (max-width: 1100px) {
  .track-toolbar {
    grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
  }
  .track-toolbar > .el-input {
    grid-column: 1 / -1;
  }
}

@media (max-width: 640px) {
  .upload-actions {
    width: 100%;
  }

  .upload-actions > .el-button,
  .upload-actions :deep(.el-upload),
  .upload-actions :deep(.el-upload .el-button) {
    flex: 1;
    width: 100%;
  }
}

@media (max-width: 767px) {
  .desktop-tracks {
    display: none;
  }
  .mobile-tracks {
    display: block;
  }
  .track-toolbar {
    padding: 16px;
    gap: 10px;
  }
  .mobile-track {
    padding: 16px;
    border-top: 1px solid var(--border-subtle);
  }
  .mobile-track-copy {
    min-width: 0;
    display: grid;
    gap: 6px;
  }
  .mobile-track-copy strong {
    color: var(--text-primary);
    font-size: 15px;
    overflow-wrap: anywhere;
  }
  .mobile-track-copy span,
  .track-meta {
    color: var(--text-secondary);
    font-size: 12px;
    line-height: 1.5;
    overflow-wrap: anywhere;
  }
  .mobile-track-footer {
    display: flex;
    justify-content: space-between;
    align-items: center;
    gap: 8px;
    margin-top: 8px;
    flex-wrap: wrap;
  }
  .track-empty {
    padding: 40px 20px;
    color: var(--text-secondary);
    text-align: center;
  }
  .has-player {
    padding-bottom: 190px;
  }
}
</style>
