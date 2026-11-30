<template>
  <div class="tracks-view admin-list-page" :class="{ 'has-player': currentTrack }">
    <div class="page-header">
      <div class="header-left">
        <p class="page-subtitle">整理曲目、补充封面与歌词，让每一首音乐都有归属。</p>
      </div>
      <div class="upload-actions">
        <el-button :icon="FolderOpened" @click="router.push({ name: 'MusicImportCreate' })">
          初始化音乐库
        </el-button>
        <el-upload
          :http-request="uploadTrack"
          :on-success="handleUploadSuccess"
          :on-error="handleUploadError"
          :show-file-list="false"
          accept=".mp3,.flac,.wav,.m4a,.aac,.ogg"
        >
          <el-button type="primary" :icon="Upload" class="upload-btn">上传音乐</el-button>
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
        <el-button native-type="button" @click="trackBrowser.reset()">重置</el-button>
      </form>
      <div v-if="filtersError" class="list-notice" role="alert">
        <span>{{ filtersError }}</span
        ><el-button text @click="loadFilterOptions">重试</el-button>
      </div>
      <div class="result-summary" role="status" aria-live="polite">
        <span>{{
          loading
            ? '正在查找音乐…'
            : error
              ? '暂时无法显示结果'
              : `共 ${pagination.total.toLocaleString('zh-CN')} 首曲目`
        }}</span>
        <el-button text :loading="loading" @click="loadTracks()">刷新</el-button>
      </div>
      <div v-if="error" class="list-notice" role="alert">
        <span>{{ error }}</span
        ><el-button @click="loadTracks()">重新加载</el-button>
      </div>
      <div v-else v-loading="loading" class="track-results" :aria-busy="loading">
        <el-table
          height="100%"
          :data="tracks"
          empty-text="没有找到匹配的曲目，可重置筛选或上传音乐"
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
                  fit="cover"
                  class="track-cover"
                />
                <div v-else class="cover-placeholder">
                  <el-icon><Picture /></el-icon>
                </div>
                <span class="track-title">{{ row.title }}</span>
              </div>
            </template>
          </el-table-column>
          <el-table-column label="艺术家" min-width="130"
            ><template #default="{ row }">{{
              row.artist?.name || '未知艺术家'
            }}</template></el-table-column
          >
          <el-table-column label="专辑" min-width="140" show-overflow-tooltip
            ><template #default="{ row }">{{
              row.album?.title || '未归属专辑'
            }}</template></el-table-column
          >
          <el-table-column label="时长" width="80"
            ><template #default="{ row }"
              ><span class="duration">{{ formatDuration(row.durationSeconds) }}</span></template
            ></el-table-column
          >
          <el-table-column label="格式" width="80"
            ><template #default="{ row }"
              ><el-tag size="small">{{ row.format || '未知' }}</el-tag></template
            ></el-table-column
          >
          <el-table-column label="歌词" width="90"
            ><template #default="{ row }"
              ><el-tag :type="row.lyricsUrl ? 'success' : 'info'" size="small">{{
                row.lyricsUrl ? '已上传' : '待补充'
              }}</el-tag></template
            ></el-table-column
          >
          <el-table-column label="操作" width="154" fixed="right">
            <template #default="{ row }"
              ><TrackActions
                :track="row"
                @play="playTrack(row)"
                @edit="editTrack(row)"
                @lyrics="viewLyrics(row)"
                @delete="deleteTrack(row.id)"
            /></template>
          </el-table-column>
        </el-table>
        <div class="mobile-tracks">
          <article v-for="track in tracks" :key="track.id" class="mobile-track">
            <div class="track-identity">
              <el-image
                v-if="toCoverProxyUrl(track.coverUrl)"
                :src="toCoverProxyUrl(track.coverUrl)"
                fit="cover"
                class="track-cover"
              />
              <div v-else class="cover-placeholder">
                <el-icon><Picture /></el-icon>
              </div>
              <div class="mobile-track-copy">
                <strong>{{ track.title }}</strong
                ><span
                  >{{ track.artist?.name || '未知艺术家' }} ·
                  {{ track.album?.title || '未归属专辑' }}</span
                >
              </div>
            </div>
            <div class="mobile-track-footer">
              <span class="track-meta"
                >{{ track.format || '未知格式' }} · {{ formatDuration(track.durationSeconds) }} ·
                {{ track.lyricsUrl ? '有歌词' : '待补歌词' }}</span
              ><TrackActions
                :track="track"
                @play="playTrack(track)"
                @edit="editTrack(track)"
                @lyrics="viewLyrics(track)"
                @delete="deleteTrack(track.id)"
              />
            </div>
          </article>
          <div v-if="!loading && tracks.length === 0" class="track-empty">
            没有找到匹配的曲目，可重置筛选或上传音乐。
          </div>
        </div>
      </div>
      <AdminPagination
        v-if="!error"
        v-model:current-page="pagination.page"
        :page-size="pagination.pageSize"
        :total="pagination.total"
        @current-change="loadTracks"
      />
    </el-card>

    <!-- Audio Player -->
    <Transition name="slide-up">
      <div v-if="currentTrack" class="audio-player">
        <div class="player-info">
          <el-image
            v-if="toCoverProxyUrl(currentTrack.coverUrl)"
            :src="toCoverProxyUrl(currentTrack.coverUrl)"
            fit="cover"
            class="player-cover"
          />
          <div v-else class="player-cover-placeholder">
            <el-icon><Headset /></el-icon>
          </div>
          <div class="player-text">
            <div class="player-title">{{ currentTrack.title }}</div>
            <div class="player-artist">{{ currentTrack.artist?.name || '未知艺术家' }}</div>
          </div>
        </div>
        <audio
          ref="audioRef"
          :src="streamUrl"
          controls
          @ended="onAudioEnded"
          @error="handlePlaybackError"
          class="player-audio"
        />
        <el-button
          :icon="Close"
          circle
          size="small"
          aria-label="关闭播放器"
          @click="stopPlayback"
          class="player-close"
        />
      </div>
    </Transition>

    <!-- Edit Dialog -->
    <el-dialog
      v-model="editDialogVisible"
      title="编辑曲目"
      width="560px"
      class="custom-dialog"
      :close-on-click-modal="false"
      :close-on-press-escape="!saving"
      :show-close="!saving"
    >
      <el-form :model="editForm" label-position="top" :disabled="saving">
        <el-form-item label="标题" :error="titleError" required>
          <el-input v-model="editForm.title" @input="titleError = ''" />
        </el-form-item>
        <el-form-item label="封面">
          <div class="cover-upload-area">
            <el-image
              v-if="toCoverProxyUrl(editForm.coverUrl)"
              :src="toCoverProxyUrl(editForm.coverUrl)"
              fit="cover"
              class="edit-cover-preview"
            />
            <el-upload
              :http-request="uploadTrackCover"
              :show-file-list="false"
              :on-success="handleCoverUpload"
              accept=".jpg,.jpeg,.png,.webp,.gif"
            >
              <el-button size="small">{{ editForm.coverUrl ? '更换封面' : '上传封面' }}</el-button>
            </el-upload>
          </div>
        </el-form-item>
        <el-form-item label="歌词">
          <div class="lyrics-upload-area">
            <el-tag v-if="editForm.lyricsUrl" type="success">已上传歌词</el-tag>
            <el-tag v-else type="info">未上传歌词</el-tag>
            <el-upload
              :http-request="uploadTrackLyrics"
              :show-file-list="false"
              :on-success="handleLyricsUpload"
              accept=".lrc,.txt"
              style="margin-left: 10px"
            >
              <el-button size="small">{{ editForm.lyricsUrl ? '更换歌词' : '上传歌词' }}</el-button>
            </el-upload>
          </div>
        </el-form-item>
        <el-form-item label="标签" :error="trackTagsError">
          <el-select
            v-model="editForm.tagIds"
            multiple
            placeholder="选择标签"
            style="width: 100%"
            :loading="loadingTags || trackTagsLoading"
            :disabled="trackTagsLoading || Boolean(trackTagsError)"
          >
            <el-option v-for="tag in allTags" :key="tag.id" :label="tag.name" :value="tag.id">
              <span>{{ tag.name }}</span>
              <span v-if="tag.category" style="margin-left: 8px; color: #999; font-size: 12px">{{
                tag.category
              }}</span>
            </el-option>
          </el-select>
        </el-form-item>
        <p class="edit-hint">封面与歌词上传后立即生效；标题与标签在保存后更新。</p>
      </el-form>
      <template #footer>
        <el-button :disabled="saving" @click="editDialogVisible = false">取消</el-button>
        <el-button
          type="primary"
          :loading="saving"
          :disabled="trackTagsLoading || Boolean(trackTagsError)"
          @click="saveTrack"
          >保存</el-button
        >
      </template>
    </el-dialog>

    <!-- Lyrics View Dialog -->
    <el-dialog v-model="lyricsDialogVisible" title="查看歌词" width="600px" class="custom-dialog">
      <div v-loading="lyricsLoading" class="lyrics-content">
        <div v-if="currentLyrics" class="lyrics-text">
          <pre>{{ currentLyrics }}</pre>
        </div>
        <div v-else-if="!lyricsLoading" class="no-lyrics">暂无歌词内容</div>
      </div>
    </el-dialog>
  </div>
</template>

<script setup lang="ts">
import { ref, reactive, onBeforeUnmount, onMounted, computed, nextTick, toRefs } from 'vue'
import { useRouter } from 'vue-router'
import { ElMessage, ElMessageBox } from 'element-plus'
import { Upload, Search, Close, Picture, Headset, FolderOpened } from '@element-plus/icons-vue'
import api, { refreshSession } from '@/api'
import { createApiUpload, createMusicImportUpload } from '@/api/upload'
import AdminPagination from '@/components/AdminPagination.vue'
import TrackActions from '@/components/TrackActions.vue'
import { createTrackBrowser } from '@/utils/trackBrowser'
import type { MusicImportUploadAccepted } from '@/types/musicImport'
import { normalizeCoverObjectKey, toCoverProxyUrl } from '@/utils/coverUrl'

const router = useRouter()
const trackBrowser = createTrackBrowser(
  async (params) => (await api.get('/api/tracks', { params })).data
)
const pagination = trackBrowser.state
const { loading, tracks, error } = toRefs(pagination)
const filters = trackBrowser.filters
const artists = ref<{ id: string; name: string }[]>([])
const albums = ref<{ id: string; title: string }[]>([])
const filtersLoading = ref(false)
const filtersError = ref('')
const saving = ref(false)
const titleError = ref('')
const trackTagsLoading = ref(false)
const trackTagsError = ref('')
let editRequest = 0

async function loadFilterOptions() {
  filtersLoading.value = true
  filtersError.value = ''
  try {
    const [artistResponse, albumResponse] = await Promise.all([
      api.get('/api/artists'),
      api.get('/api/albums')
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
const currentTrack = ref<any>(null)
const audioRef = ref<HTMLAudioElement | null>(null)
const streamUrl = ref('')
const playbackRefreshAttempted = ref(false)

const editDialogVisible = ref(false)
const editForm = reactive({
  id: '',
  title: '',
  coverUrl: '',
  lyricsUrl: '',
  tagIds: [] as string[]
})

// Lyrics view state
const lyricsDialogVisible = ref(false)
const currentLyrics = ref('')
const lyricsLoading = ref(false)

// Tags state
const allTags = ref<any[]>([])
const loadingTags = ref(false)

const coverUploadUrl = computed(() => `/api/tracks/${editForm.id}/cover`)

const lyricsUploadUrl = computed(() => `/api/tracks/${editForm.id}/lyrics`)

const uploadTrack = createMusicImportUpload()
const uploadTrackCover = createApiUpload(() => coverUploadUrl.value)
const uploadTrackLyrics = createApiUpload(() => lyricsUploadUrl.value)

function formatDuration(seconds = 0): string {
  const mins = Math.floor(seconds / 60)
  const secs = seconds % 60
  return `${mins}:${secs.toString().padStart(2, '0')}`
}

function loadTracks(page = pagination.page) {
  return trackBrowser.load(page)
}

function handleUploadSuccess(accepted: MusicImportUploadAccepted) {
  ElMessage.success('已提交分析，尚未入库')
  void router.push({ name: 'MusicImportDetail', params: { jobId: accepted.batchId } })
}

function handleUploadError() {
  ElMessage.error('提交分析失败')
}

async function playTrack(track: any) {
  stopPlayback()
  currentTrack.value = track
  playbackRefreshAttempted.value = false
  streamUrl.value = `/api/tracks/${track.id}/stream`

  await nextTick()
  try {
    await audioRef.value?.play()
  } catch {
    // Browser autoplay policy may require the native play control.
  }
}

function stopPlayback() {
  const audio = audioRef.value
  audio?.pause()
  audio?.removeAttribute('src')
  audio?.load()
  streamUrl.value = ''
  playbackRefreshAttempted.value = false
  currentTrack.value = null
}

async function handlePlaybackError() {
  if (!streamUrl.value) return

  if (!playbackRefreshAttempted.value) {
    playbackRefreshAttempted.value = true
    const failedUrl = streamUrl.value
    try {
      await refreshSession()
      if (streamUrl.value !== failedUrl) return

      streamUrl.value = ''
      await nextTick()
      streamUrl.value = failedUrl
      await nextTick()
      audioRef.value?.load()
      try {
        await audioRef.value?.play()
      } catch {
        // The refreshed stream remains available through the native play control.
      }
      return
    } catch {
      // The shared refresh handler redirects when the cookie session is no longer valid.
    }
  }

  ElMessage.error('加载音频失败')
  stopPlayback()
}

function onAudioEnded() {
  // Optionally play next track or just stop
}

async function editTrack(track: any) {
  const request = ++editRequest
  titleError.value = ''
  trackTagsError.value = ''
  trackTagsLoading.value = true
  editForm.id = track.id
  editForm.title = track.title
  editForm.coverUrl = normalizeCoverObjectKey(track.coverUrl) ?? ''
  editForm.lyricsUrl = track.lyricsUrl || ''
  editForm.tagIds = []
  editDialogVisible.value = true

  // Load all tags if not already loaded
  if (allTags.value.length === 0) {
    loadingTags.value = true
    try {
      const response = await api.get('/api/tags')
      allTags.value = response.data
    } catch (error) {
      console.error('Failed to load tags')
    } finally {
      loadingTags.value = false
    }
  }

  if (request !== editRequest) return

  // Load track's current tags
  try {
    const response = await api.get(`/api/tracks/${track.id}/tags`)
    if (request === editRequest) editForm.tagIds = response.data.map((t: any) => t.id)
  } catch (error) {
    if (request === editRequest) trackTagsError.value = '标签加载失败，请关闭后重新打开编辑。'
  } finally {
    if (request === editRequest) trackTagsLoading.value = false
  }
}

function handleCoverUpload(response: any) {
  const coverObjectKey = normalizeCoverObjectKey(response.coverUrl)
  if (coverObjectKey) {
    editForm.coverUrl = coverObjectKey
    ElMessage.success('封面上传成功')
  }
}

function handleLyricsUpload(response: any) {
  if (response.lyricsUrl) {
    editForm.lyricsUrl = response.lyricsUrl
    ElMessage.success('歌词上传成功')
  }
}

async function viewLyrics(track: any) {
  lyricsDialogVisible.value = true
  lyricsLoading.value = true
  currentLyrics.value = ''

  try {
    const response = await api.get(`/api/tracks/${track.id}/lyrics`, {
      responseType: 'text'
    })
    currentLyrics.value = response.data
  } catch (error) {
    ElMessage.error('获取歌词失败')
    currentLyrics.value = '获取歌词失败'
  } finally {
    lyricsLoading.value = false
  }
}

async function saveTrack() {
  if (saving.value || trackTagsLoading.value || trackTagsError.value) return
  if (!editForm.title.trim()) {
    titleError.value = '请输入曲目标题'
    return
  }
  saving.value = true
  try {
    await api.put(`/api/tracks/${editForm.id}`, {
      title: editForm.title.trim(),
      lyricsUrl: editForm.lyricsUrl || null
    })

    // Save tags
    await api.put(`/api/tracks/${editForm.id}/tags`, {
      tagIds: editForm.tagIds
    })

    ElMessage.success('保存成功')
    editDialogVisible.value = false
    loadTracks()
  } catch (error) {
    ElMessage.error('保存未完成，请重试。已保存的字段可能已经生效。')
  } finally {
    saving.value = false
  }
}

async function deleteTrack(id: string) {
  try {
    await ElMessageBox.confirm('确定删除此曲目？', '确认')
    await api.delete(`/api/tracks/${id}`)
    ElMessage.success('删除成功')
    loadTracks(
      tracks.value.length === 1 && pagination.page > 1 ? pagination.page - 1 : pagination.page
    )
  } catch (error: any) {
    if (error !== 'cancel' && error !== 'close') {
      ElMessage.error('删除失败')
    }
  }
}

onMounted(() => {
  void loadTracks()
  void loadFilterOptions()
})
onBeforeUnmount(() => {
  stopPlayback()
  trackBrowser.dispose()
  editRequest++
})
</script>

<style scoped>
.tracks-view {
  animation: fadeIn 0.5s ease;
}

@keyframes fadeIn {
  from {
    opacity: 0;
    transform: translateY(10px);
  }
  to {
    opacity: 1;
    transform: translateY(0);
  }
}

.page-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
  margin-bottom: 24px;
}

.page-subtitle {
  color: rgba(255, 255, 255, 0.7);
  font-size: 14px;
  margin: 0;
}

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

/* Content Card */
.content-card {
  background: rgba(255, 255, 255, 0.1);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
  border: 1px solid rgba(255, 255, 255, 0.18);
  border-radius: var(--radius-lg);
  box-shadow: 0 8px 32px rgba(0, 0, 0, 0.3);
}

.content-card :deep(.el-card__body) {
  padding: 0;
}

/* Table dark mode styling */
.content-card :deep(.el-table) {
  background: transparent;
}

.content-card :deep(.el-table tr) {
  background: transparent;
}

.content-card :deep(.el-table th.el-table__cell) {
  background: rgba(255, 255, 255, 0.05) !important;
  color: rgba(255, 255, 255, 0.9) !important;
  border-bottom: 1px solid rgba(255, 255, 255, 0.1);
}

.content-card :deep(.el-table td.el-table__cell) {
  border-bottom: 1px solid rgba(255, 255, 255, 0.08);
  color: rgba(255, 255, 255, 0.85);
}

.content-card :deep(.el-table__body tr:hover > td) {
  background: rgba(255, 255, 255, 0.08) !important;
}

/* Table Styles */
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
  background: linear-gradient(135deg, #f0f0f0 0%, #e0e0e0 100%);
  display: flex;
  align-items: center;
  justify-content: center;
  color: #bbb;
  font-size: 20px;
}

.track-title {
  font-weight: 600;
  color: #ffffff;
}

.artist-name {
  color: rgba(255, 255, 255, 0.65);
}

.duration {
  font-family: 'SF Mono', monospace;
  color: rgba(255, 255, 255, 0.6);
  font-size: 13px;
}

.format-tag {
  text-transform: uppercase;
  font-size: 11px;
}

.action-buttons {
  display: flex;
  align-items: center;
  gap: 8px;
}

.action-btn.play {
  font-size: 18px;
}

/* Audio Player */
.audio-player {
  position: fixed;
  bottom: 0;
  left: 240px;
  right: 0;
  height: 80px;
  background: linear-gradient(135deg, #1a1a2e 0%, #16213e 100%);
  display: flex;
  align-items: center;
  padding: 0 24px;
  gap: 16px;
  box-shadow: 0 -4px 20px rgba(0, 0, 0, 0.3);
  z-index: 1000;
}

.slide-up-enter-active,
.slide-up-leave-active {
  transition: all 0.3s ease;
}

.slide-up-enter-from,
.slide-up-leave-to {
  transform: translateY(100%);
  opacity: 0;
}

.player-info {
  display: flex;
  align-items: center;
  gap: 12px;
  min-width: 200px;
}

.player-cover {
  width: 56px;
  height: 56px;
  border-radius: 8px;
}

.player-cover-placeholder {
  width: 56px;
  height: 56px;
  border-radius: 8px;
  background: rgba(255, 255, 255, 0.1);
  display: flex;
  align-items: center;
  justify-content: center;
  color: rgba(255, 255, 255, 0.5);
  font-size: 24px;
}

.player-text {
  color: #fff;
}

.player-title {
  font-weight: 600;
  font-size: 14px;
}

.player-artist {
  font-size: 12px;
  color: rgba(255, 255, 255, 0.6);
}

.player-audio {
  flex: 1;
  height: 40px;
}

.player-close {
  color: rgba(255, 255, 255, 0.8);
  background: rgba(255, 255, 255, 0.1);
  border: none;
}

.player-close:hover {
  background: rgba(255, 255, 255, 0.2);
}

/* Edit Dialog */
.cover-upload-area {
  display: flex;
  align-items: center;
  gap: 16px;
}

.edit-cover-preview {
  width: 100px;
  height: 100px;
  border-radius: 8px;
}

.lyrics-upload-area {
  display: flex;
  align-items: center;
}

.lyrics-cell {
  display: flex;
  align-items: center;
  gap: 8px;
}

/* Lyrics View */
.lyrics-content {
  max-height: 70vh;
  overflow-y: auto;
  padding: 16px;
  background: #1a1a1a; /* Dark background */
  border-radius: 8px;
}

.lyrics-text pre {
  white-space: pre-wrap;
  font-family: inherit;
  margin: 0;
  line-height: 1.6;
  color: #e0e0e0; /* Light text */
}

.no-lyrics {
  text-align: center;
  color: #909399;
  padding: 20px;
}

@media (max-width: 640px) {
  .page-header {
    align-items: stretch;
    flex-direction: column;
    gap: 14px;
  }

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

.track-toolbar {
  display: grid;
  grid-template-columns: minmax(200px, 2fr) minmax(150px, 1fr) minmax(150px, 1fr) auto auto;
  gap: 12px;
  padding: 20px;
  border-bottom: 1px solid rgba(255, 255, 255, 0.12);
}
.track-toolbar .el-button {
  margin: 0;
  min-height: 40px;
}
.result-summary,
.list-notice {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 10px 20px;
  color: #dddced;
  font-size: 14px;
}
.list-notice {
  background: rgba(130, 45, 74, 0.25);
  color: #ffced5;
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
.track-title {
  overflow-wrap: anywhere;
}
.duration {
  font-variant-numeric: tabular-nums;
}
.mobile-tracks {
  display: none;
}
.edit-hint {
  color: #cbc9df;
  font-size: 12px;
  line-height: 1.7;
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
    border-top: 1px solid rgba(255, 255, 255, 0.1);
  }
  .mobile-track-copy {
    min-width: 0;
    display: grid;
    gap: 6px;
  }
  .mobile-track-copy strong {
    color: #fff;
    font-size: 15px;
    overflow-wrap: anywhere;
  }
  .mobile-track-copy span,
  .track-meta {
    color: #d0cddd;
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
    color: #e0daef;
    text-align: center;
  }
  .has-player {
    padding-bottom: 190px;
  }
}

@media (max-width: 1023px) and (min-width: 768px) {
  .audio-player {
    left: 72px;
  }
  .player-info {
    min-width: 0;
  }
}
@media (max-width: 767px) {
  .audio-player {
    left: 0;
    right: 0;
    height: auto;
    padding: 12px 16px calc(12px + env(safe-area-inset-bottom));
    display: grid;
    grid-template-columns: minmax(0, 1fr) 44px;
    gap: 10px;
  }
  .player-info {
    min-width: 0;
  }
  .player-text {
    min-width: 0;
  }
  .player-title,
  .player-artist {
    max-width: none;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .player-audio {
    grid-column: 1 / -1;
    grid-row: 2;
    width: 100%;
    min-width: 0;
    height: 40px;
  }
  .player-close {
    grid-column: 2;
    grid-row: 1;
    min-width: 44px;
    min-height: 44px;
  }
}
</style>
