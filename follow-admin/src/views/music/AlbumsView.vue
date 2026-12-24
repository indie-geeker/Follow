<template>
  <div class="albums-view admin-list-page">
    <div class="page-header">
      <div class="header-left">
        <p class="page-subtitle">管理音乐专辑</p>
      </div>
      <el-button type="primary" @click="showDialog()" class="add-btn">
        <el-icon><Plus /></el-icon>
        添加专辑
      </el-button>
    </div>

    <el-card class="content-card admin-list-card">
      <el-alert
        v-if="loadError"
        :title="loadError"
        type="error"
        show-icon
        :closable="false"
        class="list-error-alert"
      >
        <template #default>
          <el-button link type="primary" @click="loadAlbums">重试</el-button>
        </template>
      </el-alert>

      <div class="list-toolbar">
        <el-input
          v-model="searchQuery"
          placeholder="搜索专辑标题或艺术家"
          aria-label="搜索专辑标题或艺术家"
          clearable
          :prefix-icon="Search"
          class="list-toolbar__search"
        />
        <el-checkbox v-model="onlyEmpty">仅看空专辑</el-checkbox>
        <el-button :icon="Refresh" :loading="loading" @click="loadAlbums">刷新</el-button>
        <span class="list-toolbar__meta" role="status" aria-live="polite">
          共 {{ filteredAlbums.length }} / {{ albums.length }} 张专辑
        </span>
      </div>

      <el-table
        height="100%"
        :data="pagedAlbums"
        v-loading="loading"
        :empty-text="searchQuery.trim() || onlyEmpty ? '没有匹配的专辑' : '暂无专辑'"
        class="custom-table"
      >
        <el-table-column prop="title" label="标题" min-width="150">
          <template #default="{ row }">
            <div class="album-cell">
              <el-image
                v-if="toCoverProxyUrl(row.coverUrl)"
                :src="toCoverProxyUrl(row.coverUrl)"
                lazy
                class="album-cover"
                fit="cover"
              />
              <div v-else class="album-cover">
                <el-icon><Collection /></el-icon>
              </div>
              <span class="album-title">{{ row.title }}</span>
            </div>
          </template>
        </el-table-column>
        <el-table-column label="艺术家" min-width="120">
          <template #default="{ row }">
            <span class="artist-name">{{ row.artist?.name || '-' }}</span>
          </template>
        </el-table-column>
        <el-table-column prop="year" label="年份" width="100">
          <template #default="{ row }">
            <span :class="{ 'empty-value': !row.year }">{{ formatOptionalYear(row.year) }}</span>
          </template>
        </el-table-column>
        <el-table-column label="曲目数" width="90" align="center">
          <template #default="{ row }">
            <el-button
              v-if="(row.trackCount ?? 0) > 0"
              link
              type="primary"
              @click="router.push({ name: 'Tracks', query: { albumId: row.id } })"
            >
              {{ row.trackCount }}
            </el-button>
            <span v-else class="empty-value">0</span>
          </template>
        </el-table-column>
        <el-table-column label="操作" width="150">
          <template #default="{ row }">
            <div class="action-buttons">
              <el-button link type="primary" @click="showDialog(row)">编辑</el-button>
              <el-button link type="danger" @click="deleteAlbum(row.id)">删除</el-button>
            </div>
          </template>
        </el-table-column>
      </el-table>

      <AdminPagination
        v-model:current-page="page"
        v-model:page-size="pageSize"
        :total="filteredAlbums.length"
        @size-change="page = 1"
      />
    </el-card>

    <el-dialog
      v-model="dialogVisible"
      :title="form.id ? '编辑专辑' : '添加专辑'"
      width="500px"
      :close-on-click-modal="false"
      :close-on-press-escape="!saving && !uploadingCover"
      :show-close="!saving && !uploadingCover"
      @closed="resetValidation"
    >
      <el-form
        ref="formRef"
        :model="form"
        :rules="rules"
        label-width="80px"
        :disabled="saving"
        @submit.prevent="saveAlbum"
      >
        <el-form-item label="标题" prop="title">
          <el-input v-model="form.title" placeholder="请输入专辑标题" />
        </el-form-item>
        <el-form-item label="年份" prop="year">
          <el-input-number v-model="form.year" :min="1900" :max="2100" />
        </el-form-item>

        <el-form-item label="封面">
          <div class="cover-edit-area">
            <div class="upload-section" v-if="form.id">
              <el-image
                v-if="toCoverProxyUrl(form.coverUrl)"
                :src="toCoverProxyUrl(form.coverUrl)"
                class="edit-preview"
                fit="cover"
              />
              <el-upload
                :before-upload="beforeCoverUpload"
                :http-request="uploadAlbumCover"
                :show-file-list="false"
                :on-success="handleCoverUpload"
                :on-error="handleCoverUploadError"
                :disabled="uploadingCover || saving"
                accept=".jpg,.jpeg,.png,.webp,.gif"
              >
                <el-button type="primary" size="small" :loading="uploadingCover">
                  {{ uploadingCover ? '上传中…' : '上传封面文件' }}
                </el-button>
              </el-upload>
            </div>
            <div v-else class="upload-tip">
              保存后可上传本地图片
            </div>
          </div>
        </el-form-item>
        <el-form-item label="艺术家" prop="artistId">
          <el-select v-model="form.artistId" filterable clearable placeholder="选择艺术家" style="width: 100%">
            <el-option v-for="a in artists" :key="a.id" :label="a.name" :value="a.id" />
          </el-select>
        </el-form-item>
      </el-form>
      <template #footer>
        <el-button :disabled="saving || uploadingCover" @click="dialogVisible = false">取消</el-button>
        <el-button type="primary" :loading="saving" :disabled="uploadingCover" @click="saveAlbum">保存</el-button>
      </template>
    </el-dialog>
  </div>
</template>

<script setup lang="ts">
import { ref, reactive, onMounted, onBeforeUnmount, computed, watch } from 'vue'
import { useRouter } from 'vue-router'
import { ElMessage, ElMessageBox, type FormInstance, type FormRules } from 'element-plus'
import type { UploadRequestHandler } from 'element-plus/es/components/upload/src/upload'
import { Plus, Collection, Refresh, Search } from '@element-plus/icons-vue'
import api from '@/api'
import { createApiUpload } from '@/api/upload'
import AdminPagination from '@/components/AdminPagination.vue'
import type { Album, ArtistRef, CoverUploadResponse } from '@/types/music'
import { getApiErrorMessage } from '@/utils/apiError'
import { normalizeCoverObjectKey, toCoverProxyUrl } from '@/utils/coverUrl'
import { formatOptionalYear, normalizeOptionalYear } from '@/utils/display'
import { isConfirmDismissed } from '@/utils/confirm'
import { createLatestRequestGate } from '@/utils/latestRequest'

const MAX_COVER_BYTES = 10 * 1024 * 1024

interface AlbumForm {
  id: string
  title: string
  year: number | undefined
  artistId: string
  coverUrl: string
}

const router = useRouter()
const loading = ref(false)
const loadError = ref('')
const saving = ref(false)
const uploadingCover = ref(false)
const searchQuery = ref('')
const onlyEmpty = ref(false)
const page = ref(1)
const pageSize = ref(50)
const albums = ref<Album[]>([])
const artists = ref<ArtistRef[]>([])
const dialogVisible = ref(false)
const formRef = ref<FormInstance>()
const loadGate = createLatestRequestGate()
let coverUploadAlbumId = ''
const form = reactive<AlbumForm>({
  id: '',
  title: '',
  year: new Date().getFullYear(),
  artistId: '',
  coverUrl: ''
})

const rules: FormRules<AlbumForm> = {
  title: [
    {
      required: true,
      validator: (_rule, value: string, callback) => {
        if (!value || !value.trim()) {
          callback(new Error('请输入专辑标题'))
          return
        }
        callback()
      },
      trigger: ['blur', 'change']
    }
  ]
}

const filteredAlbums = computed(() => {
  const query = searchQuery.value.trim().toLowerCase()
  return albums.value.filter((album) => {
    if (onlyEmpty.value && (album.trackCount ?? 0) > 0) return false
    if (!query) return true
    const title = String(album.title || '').toLowerCase()
    const artistName = String(album.artist?.name || '').toLowerCase()
    return title.includes(query) || artistName.includes(query)
  })
})

const pagedAlbums = computed(() => {
  const start = (page.value - 1) * pageSize.value
  return filteredAlbums.value.slice(start, start + pageSize.value)
})

watch([searchQuery, onlyEmpty], () => {
  page.value = 1
})

const coverUploadUrl = computed(() => `/api/albums/${form.id}/cover`)
const rawUploadAlbumCover = createApiUpload(() => coverUploadUrl.value)

function beforeCoverUpload(rawFile: File): boolean {
  if (rawFile.size > MAX_COVER_BYTES) {
    ElMessage.warning('封面图片不能超过 10 MB')
    return false
  }
  return true
}

const uploadAlbumCover: UploadRequestHandler = async (options) => {
  coverUploadAlbumId = form.id
  uploadingCover.value = true
  try {
    return await rawUploadAlbumCover(options)
  } finally {
    uploadingCover.value = false
  }
}

async function loadAlbums() {
  const token = loadGate.begin()
  loading.value = true
  loadError.value = ''
  try {
    const [albumsRes, artistsRes] = await Promise.all([
      api.get<Album[]>('/api/albums'),
      api.get<ArtistRef[]>('/api/artists')
    ])
    if (!loadGate.isLatest(token)) return
    albums.value = albumsRes.data
    artists.value = artistsRes.data
  } catch (err) {
    if (loadGate.isLatest(token)) {
      loadError.value = getApiErrorMessage(err, '加载专辑失败')
      ElMessage.error(loadError.value)
    }
  } finally {
    if (loadGate.isLatest(token)) loading.value = false
  }
}

function showDialog(album?: Album) {
  form.id = album?.id || ''
  form.title = album?.title || ''
  form.year = album ? album?.year ?? undefined : new Date().getFullYear()
  form.artistId = album?.artist?.id || ''
  form.coverUrl = normalizeCoverObjectKey(album?.coverUrl) ?? ''
  dialogVisible.value = true
}

function resetValidation() {
  formRef.value?.clearValidate()
}

function handleCoverUpload(response: CoverUploadResponse) {
  const coverObjectKey = normalizeCoverObjectKey(response.coverUrl)
  if (coverObjectKey) {
    if (form.id === coverUploadAlbumId) {
      form.coverUrl = coverObjectKey
    }
    ElMessage.success('封面上传成功')
    void loadAlbums()
  }
}

function handleCoverUploadError(error: unknown) {
  ElMessage.error(getApiErrorMessage(error, '封面上传失败'))
}

async function saveAlbum() {
  if (!formRef.value || saving.value) return
  const valid = await formRef.value.validate().catch(() => false)
  if (!valid) return

  saving.value = true
  try {
    const data = {
      title: form.title.trim(),
      year: normalizeOptionalYear(form.year),
      artistId: form.artistId || null
    }
    if (form.id) {
      await api.put(`/api/albums/${form.id}`, data)
    } else {
      await api.post('/api/albums', data)
    }
    ElMessage.success('保存成功')
    dialogVisible.value = false
    await loadAlbums()
  } catch (error) {
    ElMessage.error(getApiErrorMessage(error, '保存失败'))
  } finally {
    saving.value = false
  }
}

async function deleteAlbum(id: string) {
  try {
    await ElMessageBox.confirm('确定删除此专辑？所属曲目将保留但取消专辑关联。', '确认', {
      type: 'warning'
    })
    await api.delete(`/api/albums/${id}`)
    ElMessage.success('删除成功')
    await loadAlbums()
  } catch (e: unknown) {
    if (!isConfirmDismissed(e)) ElMessage.error(getApiErrorMessage(e, '删除失败'))
  }
}

onMounted(loadAlbums)
onBeforeUnmount(() => loadGate.invalidate())
</script>

<style scoped>
.list-error-alert {
  margin-bottom: 12px;
}

.add-btn {
  padding: 12px 20px;
  font-weight: 600;
}

.album-cell {
  display: flex;
  align-items: center;
  gap: 12px;
}

.album-cover {
  width: 40px;
  height: 40px;
  border-radius: 8px;
  background: var(--gradient-albums);
  color: #ffffff;
  display: flex;
  align-items: center;
  justify-content: center;
  font-size: 18px;
  flex-shrink: 0;
  box-shadow: 0 2px 8px rgba(67, 233, 123, 0.3);
}

.album-title {
  font-weight: 600;
  color: var(--text-primary);
}

.artist-name {
  color: var(--text-secondary);
}

.empty-value {
  color: var(--text-muted);
}

.cover-edit-area {
  width: 100%;
}

.upload-section {
  display: flex;
  align-items: center;
  gap: 12px;
}

.edit-preview {
  width: 60px;
  height: 60px;
  border-radius: 6px;
  border: 1px solid var(--border-color);
}

.upload-tip {
  font-size: 12px;
  color: var(--text-muted);
  margin-top: 4px;
}
</style>
