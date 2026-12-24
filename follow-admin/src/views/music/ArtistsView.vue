<template>
  <div class="artists-view admin-list-page">
    <div class="page-header">
      <div class="header-left">
        <p class="page-subtitle">管理音乐创作者信息</p>
      </div>
      <el-button type="primary" @click="showDialog()" class="add-btn">
        <el-icon><Plus /></el-icon>
        添加艺术家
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
          <el-button link type="primary" @click="loadArtists">重试</el-button>
        </template>
      </el-alert>

      <div class="list-toolbar">
        <el-input
          v-model="searchQuery"
          placeholder="搜索艺术家名称"
          aria-label="搜索艺术家名称"
          clearable
          :prefix-icon="Search"
          class="list-toolbar__search"
        />
        <el-checkbox v-model="onlyEmpty">仅看空艺术家</el-checkbox>
        <el-button :icon="Refresh" :loading="loading" @click="loadArtists">刷新</el-button>
        <span class="list-toolbar__meta" role="status" aria-live="polite">
          共 {{ filteredArtists.length }} / {{ artists.length }} 位艺术家
        </span>
      </div>

      <el-table
        height="100%"
        :data="pagedArtists"
        v-loading="loading"
        :empty-text="searchQuery.trim() || onlyEmpty ? '没有匹配的艺术家' : '暂无艺术家'"
        class="custom-table"
      >
        <el-table-column prop="name" label="名称" min-width="150">
          <template #default="{ row }">
            <div class="artist-cell">
              <el-image
                v-if="toCoverProxyUrl(row.coverUrl)"
                :src="toCoverProxyUrl(row.coverUrl)"
                lazy
                class="artist-avatar"
                fit="cover"
              />
              <div v-else class="artist-avatar">
                {{ row.name?.charAt(0)?.toUpperCase() }}
              </div>
              <span class="artist-name">{{ row.name }}</span>
            </div>
          </template>
        </el-table-column>
        <el-table-column prop="bio" label="简介" show-overflow-tooltip>
          <template #default="{ row }">
            <span class="bio-text">{{ row.bio || '暂无简介' }}</span>
          </template>
        </el-table-column>
        <el-table-column label="曲目数" width="90" align="center">
          <template #default="{ row }">
            <el-button
              v-if="(row.trackCount ?? 0) > 0"
              link
              type="primary"
              @click="router.push({ name: 'Tracks', query: { artistId: row.id } })"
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
              <el-button link type="danger" @click="deleteArtist(row.id)">删除</el-button>
            </div>
          </template>
        </el-table-column>
      </el-table>

      <AdminPagination
        v-model:current-page="page"
        v-model:page-size="pageSize"
        :total="filteredArtists.length"
        @size-change="page = 1"
      />
    </el-card>

    <el-dialog
      v-model="dialogVisible"
      :title="form.id ? '编辑艺术家' : '添加艺术家'"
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
        @submit.prevent="saveArtist"
      >
        <el-form-item label="名称" prop="name">
          <el-input v-model="form.name" placeholder="请输入艺术家名称" />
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
                :http-request="uploadArtistCover"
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

        <el-form-item label="简介" prop="bio">
          <el-input v-model="form.bio" type="textarea" :rows="4" placeholder="请输入艺术家简介" />
        </el-form-item>
      </el-form>
      <template #footer>
        <el-button :disabled="saving || uploadingCover" @click="dialogVisible = false">取消</el-button>
        <el-button type="primary" :loading="saving" :disabled="uploadingCover" @click="saveArtist">保存</el-button>
      </template>
    </el-dialog>
  </div>
</template>

<script setup lang="ts">
import { ref, reactive, onMounted, onBeforeUnmount, computed, watch } from 'vue'
import { useRouter } from 'vue-router'
import { ElMessage, ElMessageBox, type FormInstance, type FormRules } from 'element-plus'
import type { UploadRequestHandler } from 'element-plus/es/components/upload/src/upload'
import { Plus, Refresh, Search } from '@element-plus/icons-vue'
import api from '@/api'
import { createApiUpload } from '@/api/upload'
import AdminPagination from '@/components/AdminPagination.vue'
import type { Artist, CoverUploadResponse } from '@/types/music'
import { getApiErrorMessage } from '@/utils/apiError'
import { normalizeCoverObjectKey, toCoverProxyUrl } from '@/utils/coverUrl'
import { isConfirmDismissed } from '@/utils/confirm'
import { createLatestRequestGate } from '@/utils/latestRequest'

const MAX_COVER_BYTES = 10 * 1024 * 1024

interface ArtistForm {
  id: string
  name: string
  bio: string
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
const artists = ref<Artist[]>([])
const dialogVisible = ref(false)
const formRef = ref<FormInstance>()
const loadGate = createLatestRequestGate()
let coverUploadArtistId = ''
const form = reactive<ArtistForm>({ id: '', name: '', bio: '', coverUrl: '' })

const rules: FormRules<ArtistForm> = {
  name: [
    {
      required: true,
      validator: (_rule, value: string, callback) => {
        if (!value || !value.trim()) {
          callback(new Error('请输入艺术家名称'))
          return
        }
        callback()
      },
      trigger: ['blur', 'change']
    }
  ]
}

const filteredArtists = computed(() => {
  const query = searchQuery.value.trim().toLowerCase()
  return artists.value.filter((artist) => {
    if (onlyEmpty.value && (artist.trackCount ?? 0) > 0) return false
    if (!query) return true
    return String(artist.name || '').toLowerCase().includes(query)
  })
})

const pagedArtists = computed(() => {
  const start = (page.value - 1) * pageSize.value
  return filteredArtists.value.slice(start, start + pageSize.value)
})

watch([searchQuery, onlyEmpty], () => {
  page.value = 1
})

const coverUploadUrl = computed(() => `/api/artists/${form.id}/cover`)
const rawUploadArtistCover = createApiUpload(() => coverUploadUrl.value)

function beforeCoverUpload(rawFile: File): boolean {
  if (rawFile.size > MAX_COVER_BYTES) {
    ElMessage.warning('封面图片不能超过 10 MB')
    return false
  }
  return true
}

const uploadArtistCover: UploadRequestHandler = async (options) => {
  coverUploadArtistId = form.id
  uploadingCover.value = true
  try {
    return await rawUploadArtistCover(options)
  } finally {
    uploadingCover.value = false
  }
}

async function loadArtists() {
  const token = loadGate.begin()
  loading.value = true
  loadError.value = ''
  try {
    const response = await api.get<Artist[]>('/api/artists')
    if (!loadGate.isLatest(token)) return
    artists.value = response.data
  } catch (err) {
    if (loadGate.isLatest(token)) {
      loadError.value = getApiErrorMessage(err, '加载艺术家失败')
      ElMessage.error(loadError.value)
    }
  } finally {
    if (loadGate.isLatest(token)) loading.value = false
  }
}

function showDialog(artist?: Artist) {
  form.id = artist?.id || ''
  form.name = artist?.name || ''
  form.bio = artist?.bio || ''
  form.coverUrl = normalizeCoverObjectKey(artist?.coverUrl) ?? ''
  dialogVisible.value = true
}

function resetValidation() {
  formRef.value?.clearValidate()
}

function handleCoverUpload(response: CoverUploadResponse) {
  const coverObjectKey = normalizeCoverObjectKey(response.coverUrl)
  if (coverObjectKey) {
    if (form.id === coverUploadArtistId) {
      form.coverUrl = coverObjectKey
    }
    ElMessage.success('封面上传成功')
    void loadArtists()
  }
}

function handleCoverUploadError(error: unknown) {
  ElMessage.error(getApiErrorMessage(error, '封面上传失败'))
}

async function saveArtist() {
  if (!formRef.value || saving.value) return
  const valid = await formRef.value.validate().catch(() => false)
  if (!valid) return

  saving.value = true
  try {
    const payload = {
      name: form.name.trim(),
      bio: form.bio.trim() || null
    }
    if (form.id) {
      await api.put(`/api/artists/${form.id}`, payload)
    } else {
      await api.post('/api/artists', payload)
    }
    ElMessage.success('保存成功')
    dialogVisible.value = false
    await loadArtists()
  } catch (error) {
    ElMessage.error(getApiErrorMessage(error, '保存失败'))
  } finally {
    saving.value = false
  }
}

async function deleteArtist(id: string) {
  try {
    await ElMessageBox.confirm('确定删除此艺术家？关联专辑与曲目将保留但取消艺术家关联。', '确认', {
      type: 'warning'
    })
    await api.delete(`/api/artists/${id}`)
    ElMessage.success('删除成功')
    await loadArtists()
  } catch (e: unknown) {
    if (!isConfirmDismissed(e)) ElMessage.error(getApiErrorMessage(e, '删除失败'))
  }
}

onMounted(loadArtists)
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

.artist-cell {
  display: flex;
  align-items: center;
  gap: 12px;
}

.artist-avatar {
  width: 40px;
  height: 40px;
  border-radius: 10px;
  background: var(--gradient-artists);
  color: #ffffff;
  display: flex;
  align-items: center;
  justify-content: center;
  font-weight: 600;
  font-size: 16px;
  flex-shrink: 0;
  box-shadow: 0 2px 8px rgba(79, 172, 254, 0.3);
}

.artist-name {
  font-weight: 600;
  color: var(--text-primary);
}

.bio-text {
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
