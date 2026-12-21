<template>
  <el-dialog
    v-model="visible"
    title="编辑曲目"
    width="560px"
    class="custom-dialog"
    :close-on-click-modal="false"
    :close-on-press-escape="!dialogBusy"
    :show-close="!dialogBusy"
  >
    <div v-if="form.metadataLocked" class="lock-banner" role="status">
      <div>
        <el-tag size="small" type="warning">元数据已锁定</el-tag>
        <span>增量同步不会覆盖手工修改的标题、艺术家与专辑。</span>
      </div>
      <el-button
        link
        type="warning"
        :loading="unlocking"
        :disabled="dialogBusy"
        @click="unlockMetadata"
      >
        解除锁定
      </el-button>
    </div>
    <el-form :model="form" label-position="top" :disabled="saving" @submit.prevent="emit('save')">
      <el-form-item label="标题" :error="titleError" required>
        <el-input v-model="form.title" @input="emit('clear-title-error')" />
      </el-form-item>
      <div class="edit-select-row">
        <el-form-item label="艺术家">
          <el-select
            v-model="form.artistId"
            filterable
            clearable
            placeholder="选择艺术家"
            style="width: 100%"
            :loading="filtersLoading"
          >
            <el-option
              v-for="artist in artists"
              :key="artist.id"
              :label="artist.name"
              :value="artist.id"
            />
          </el-select>
        </el-form-item>
        <el-form-item label="专辑">
          <el-select
            v-model="form.albumId"
            filterable
            clearable
            placeholder="选择专辑"
            style="width: 100%"
            :loading="filtersLoading"
          >
            <el-option
              v-for="album in albums"
              :key="album.id"
              :label="album.title"
              :value="album.id"
            />
          </el-select>
        </el-form-item>
      </div>
      <el-form-item label="封面">
        <div class="cover-upload-area">
          <el-image
            v-if="toCoverProxyUrl(form.coverUrl)"
            :src="toCoverProxyUrl(form.coverUrl)"
            fit="cover"
            class="edit-cover-preview"
          />
          <el-upload
            :before-upload="beforeCoverUpload"
            :http-request="uploadTrackCover"
            :show-file-list="false"
            :on-success="handleCoverUpload"
            :on-error="handleCoverUploadError"
            :disabled="uploadingCover || saving"
            accept=".jpg,.jpeg,.png,.webp,.gif"
          >
            <el-button size="small" :loading="uploadingCover">
              {{ uploadingCover ? '上传中…' : (form.coverUrl ? '更换封面' : '上传封面') }}
            </el-button>
          </el-upload>
        </div>
      </el-form-item>
      <el-form-item label="歌词">
        <div class="lyrics-upload-area">
          <el-tag v-if="form.lyricsUrl" type="success">已上传歌词</el-tag>
          <el-tag v-else type="info">未上传歌词</el-tag>
          <el-upload
            :before-upload="beforeLyricsUpload"
            :http-request="uploadTrackLyrics"
            :show-file-list="false"
            :on-success="handleLyricsUpload"
            :on-error="handleLyricsUploadError"
            :disabled="uploadingLyrics || saving"
            accept=".lrc,.txt"
            style="margin-left: 10px"
          >
            <el-button size="small" :loading="uploadingLyrics">
              {{ uploadingLyrics ? '上传中…' : (form.lyricsUrl ? '更换歌词' : '上传歌词') }}
            </el-button>
          </el-upload>
        </div>
      </el-form-item>
      <el-form-item label="标签" :error="trackTagsError">
        <el-select
          v-model="form.tagIds"
          multiple
          placeholder="选择标签"
          style="width: 100%"
          :loading="loadingTags || trackTagsLoading"
          :disabled="trackTagsLoading || Boolean(trackTagsError)"
        >
          <el-option v-for="tag in allTags" :key="tag.id" :label="tag.name" :value="tag.id">
            <span>{{ tag.name }}</span>
            <span v-if="tag.category" class="tag-option-category">{{ tag.category }}</span>
          </el-option>
        </el-select>
      </el-form-item>
      <p class="edit-hint">封面与歌词上传后立即生效；标题、艺术家、专辑与标签在保存后更新。</p>
    </el-form>
    <template #footer>
      <el-button :disabled="dialogBusy" @click="visible = false">取消</el-button>
      <el-button
        type="primary"
        :loading="saving"
        :disabled="uploadingCover || uploadingLyrics || unlocking || trackTagsLoading || Boolean(trackTagsError)"
        @click="emit('save')"
      >
        保存
      </el-button>
    </template>
  </el-dialog>
</template>

<script setup lang="ts">
import { computed, ref } from 'vue'
import { ElMessage, ElMessageBox } from 'element-plus'
import type { UploadRequestHandler } from 'element-plus/es/components/upload/src/upload'
import api from '@/api'
import { createApiUpload } from '@/api/upload'
import type {
  AlbumRef,
  ArtistRef,
  CoverUploadResponse,
  LyricsUploadResponse,
  Tag,
  TrackEditForm
} from '@/types/music'
import { getApiErrorMessage } from '@/utils/apiError'
import { isConfirmDismissed } from '@/utils/confirm'
import { normalizeCoverObjectKey, toCoverProxyUrl } from '@/utils/coverUrl'

const MAX_COVER_BYTES = 10 * 1024 * 1024
const MAX_LYRICS_BYTES = 1024 * 1024

const visible = defineModel<boolean>('visible', { required: true })

const props = defineProps<{
  form: TrackEditForm
  artists: ArtistRef[]
  albums: AlbumRef[]
  allTags: Tag[]
  filtersLoading: boolean
  loadingTags: boolean
  trackTagsLoading: boolean
  trackTagsError: string
  titleError: string
  saving: boolean
}>()

const emit = defineEmits<{
  save: []
  'asset-updated': []
  'metadata-unlocked': []
  'clear-title-error': []
}>()

const uploadingCover = ref(false)
const uploadingLyrics = ref(false)
const unlocking = ref(false)
const dialogBusy = computed(() =>
  props.saving || uploadingCover.value || uploadingLyrics.value || unlocking.value
)
let coverUploadTrackId = ''
let lyricsUploadTrackId = ''

const coverUploadUrl = computed(() => `/api/tracks/${props.form.id}/cover`)
const lyricsUploadUrl = computed(() => `/api/tracks/${props.form.id}/lyrics`)

const rawUploadTrackCover = createApiUpload(() => coverUploadUrl.value)
const rawUploadTrackLyrics = createApiUpload(() => lyricsUploadUrl.value)

function beforeCoverUpload(rawFile: File): boolean {
  if (rawFile.size > MAX_COVER_BYTES) {
    ElMessage.warning('封面图片不能超过 10 MB')
    return false
  }
  return true
}

function beforeLyricsUpload(rawFile: File): boolean {
  if (rawFile.size > MAX_LYRICS_BYTES) {
    ElMessage.warning('歌词文件不能超过 1 MB')
    return false
  }
  return true
}

const uploadTrackCover: UploadRequestHandler = async (options) => {
  coverUploadTrackId = props.form.id
  uploadingCover.value = true
  try {
    return await rawUploadTrackCover(options)
  } finally {
    uploadingCover.value = false
  }
}

const uploadTrackLyrics: UploadRequestHandler = async (options) => {
  lyricsUploadTrackId = props.form.id
  uploadingLyrics.value = true
  try {
    return await rawUploadTrackLyrics(options)
  } finally {
    uploadingLyrics.value = false
  }
}

function handleCoverUpload(response: CoverUploadResponse) {
  const coverObjectKey = normalizeCoverObjectKey(response.coverUrl)
  if (coverObjectKey) {
    if (props.form.id === coverUploadTrackId) {
      props.form.coverUrl = coverObjectKey
    }
    ElMessage.success('封面上传成功')
    emit('asset-updated')
  }
}

function handleCoverUploadError(error: unknown) {
  ElMessage.error(getApiErrorMessage(error, '封面上传失败'))
}

function handleLyricsUpload(response: LyricsUploadResponse) {
  if (response.lyricsUrl) {
    if (props.form.id === lyricsUploadTrackId) {
      props.form.lyricsUrl = response.lyricsUrl
    }
    ElMessage.success('歌词上传成功')
    emit('asset-updated')
  }
}

function handleLyricsUploadError(error: unknown) {
  ElMessage.error(getApiErrorMessage(error, '歌词上传失败'))
}

async function unlockMetadata() {
  const targetId = props.form.id
  if (!targetId || dialogBusy.value) return
  try {
    await ElMessageBox.confirm(
      '解除锁定后，下次增量或全量同步将重新根据音频文件标签更新此曲目的标题、艺术家与专辑。是否继续？',
      '解除元数据锁定',
      { type: 'warning', confirmButtonText: '确认解锁', cancelButtonText: '取消' }
    )
  } catch {
    return
  }

  unlocking.value = true
  try {
    await api.post(`/api/tracks/${targetId}/unlock-metadata`)
    ElMessage.success('已解除元数据锁定，将在下次同步时重新读取文件标签')
    if (props.form.id === targetId) {
      emit('metadata-unlocked')
    }
  } catch (err) {
    if (!isConfirmDismissed(err)) {
      ElMessage.error(getApiErrorMessage(err, '解除锁定失败'))
    }
  } finally {
    unlocking.value = false
  }
}
</script>

<style scoped>
.lock-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 16px;
  padding: 10px 12px;
  border-radius: 8px;
  background: var(--bg-notice-warning);
  border: 1px solid var(--border-notice-warning);
  color: var(--text-warning);
  font-size: 12px;
}

.lock-banner > div {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
}

.edit-select-row {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 12px;
}

.cover-upload-area {
  display: flex;
  align-items: center;
  gap: 16px;
}

.edit-cover-preview {
  width: 100px;
  height: 100px;
  border-radius: 8px;
  border: 1px solid var(--border-color);
}

.lyrics-upload-area {
  display: flex;
  align-items: center;
}

.tag-option-category {
  margin-left: 8px;
  color: var(--text-muted);
  font-size: 12px;
}

.edit-hint {
  color: var(--text-muted);
  font-size: 12px;
  line-height: 1.7;
}

@media (max-width: 640px) {
  .lock-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 16px;
  padding: 10px 12px;
  border-radius: 8px;
  background: var(--bg-notice-warning);
  border: 1px solid var(--border-notice-warning);
  color: var(--text-warning);
  font-size: 12px;
}

.lock-banner > div {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
}

.edit-select-row {
    grid-template-columns: 1fr;
    gap: 0;
  }
}
</style>
