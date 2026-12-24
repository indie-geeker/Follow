<template>
  <div class="tags-view admin-list-page">
    <div class="page-header">
      <div class="header-left">
        <p class="page-subtitle">管理音乐标签分类</p>
      </div>
      <el-button type="primary" :icon="Plus" @click="showCreateDialog" class="create-btn">
        新建标签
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
          <el-button link type="primary" @click="loadTags">重试</el-button>
        </template>
      </el-alert>

      <div class="list-toolbar">
        <el-input
          v-model="searchQuery"
          placeholder="搜索标签名称或分类"
          aria-label="搜索标签名称或分类"
          clearable
          :prefix-icon="Search"
          class="list-toolbar__search"
        />
        <el-button :icon="Refresh" :loading="loading" @click="loadTags">刷新</el-button>
        <span class="list-toolbar__meta" role="status" aria-live="polite">
          共 {{ filteredTags.length }} / {{ tags.length }} 个标签
        </span>
      </div>

      <el-table
        height="100%"
        :data="pagedTags"
        v-loading="loading"
        :empty-text="searchQuery.trim() ? '没有匹配的标签' : '暂无标签'"
        style="width: 100%"
        class="custom-table"
      >
        <el-table-column prop="name" label="标签名称" min-width="180">
          <template #default="{ row }">
            <div class="tag-identity">
              <el-image
                v-if="toCoverProxyUrl(row.coverUrl)"
                :src="toCoverProxyUrl(row.coverUrl)"
                lazy
                fit="cover"
                class="tag-cover"
              />
              <span v-else class="cover-empty" aria-hidden="true">
                <el-icon><PriceTag /></el-icon>
              </span>
              <span class="tag-name">{{ row.name }}</span>
            </div>
          </template>
        </el-table-column>
        <el-table-column prop="category" label="分类" width="120">
          <template #default="{ row }">
            <el-tag v-if="row.category" size="small" class="category-tag">{{ row.category }}</el-tag>
            <span v-else class="no-category">—</span>
          </template>
        </el-table-column>
        <el-table-column prop="trackCount" label="曲目数" width="100">
          <template #default="{ row }">
            <span class="track-count">{{ row.trackCount }}</span>
          </template>
        </el-table-column>
        <el-table-column label="创建时间" width="180">
          <template #default="{ row }">
            <span class="date">{{ formatDateTime(row.createdAt, 'full') }}</span>
          </template>
        </el-table-column>
        <el-table-column label="操作" width="150" fixed="right">
          <template #default="{ row }">
            <div class="action-buttons">
              <el-button link type="primary" @click="editTag(row)">
                编辑
              </el-button>
              <el-button link type="danger" @click="deleteTag(row.id)">
                删除
              </el-button>
            </div>
          </template>
        </el-table-column>
      </el-table>

      <AdminPagination
        v-model:current-page="page"
        v-model:page-size="pageSize"
        :total="filteredTags.length"
        @size-change="page = 1"
      />
    </el-card>

    <!-- Create/Edit Dialog -->
    <el-dialog
      v-model="dialogVisible"
      :title="isEditing ? '编辑标签' : '新建标签'"
      width="450px"
      class="custom-dialog"
      :close-on-click-modal="false"
      :close-on-press-escape="!saving"
      :show-close="!saving"
      @closed="resetValidation"
    >
      <el-form
        ref="formRef"
        :model="tagForm"
        :rules="rules"
        label-width="80px"
        :disabled="saving"
        @submit.prevent="saveTag"
      >
        <el-form-item label="标签名称" prop="name">
          <el-input v-model="tagForm.name" placeholder="输入标签名称" />
        </el-form-item>
        <el-form-item label="分类" prop="category">
          <el-select v-model="tagForm.category" placeholder="选择分类" clearable style="width: 100%">
            <el-option label="风格" value="风格" />
            <el-option label="榜单" value="榜单" />
            <el-option label="场景" value="场景" />
            <el-option label="心情" value="心情" />
            <el-option label="年代" value="年代" />
          </el-select>
        </el-form-item>
      </el-form>
      <template #footer>
        <el-button :disabled="saving" @click="dialogVisible = false">取消</el-button>
        <el-button type="primary" @click="saveTag" :loading="saving">保存</el-button>
      </template>
    </el-dialog>
  </div>
</template>

<script setup lang="ts">
import { computed, ref, reactive, onMounted, onBeforeUnmount, watch } from 'vue'
import { ElMessage, ElMessageBox, type FormInstance, type FormRules } from 'element-plus'
import { Plus, PriceTag, Refresh, Search } from '@element-plus/icons-vue'
import api from '@/api'
import AdminPagination from '@/components/AdminPagination.vue'
import type { Tag } from '@/types/music'
import { getApiErrorMessage } from '@/utils/apiError'
import { toCoverProxyUrl } from '@/utils/coverUrl'
import { isConfirmDismissed } from '@/utils/confirm'
import { formatDateTime } from '@/utils/formatters'
import { createLatestRequestGate } from '@/utils/latestRequest'

interface TagForm {
  name: string
  category: string
}

const loading = ref(false)
const loadError = ref('')
const saving = ref(false)
const searchQuery = ref('')
const page = ref(1)
const pageSize = ref(50)
const tags = ref<Tag[]>([])
const dialogVisible = ref(false)
const isEditing = ref(false)
const editingId = ref<string | null>(null)
const formRef = ref<FormInstance>()
const loadGate = createLatestRequestGate()

const tagForm = reactive<TagForm>({
  name: '',
  category: ''
})

const rules: FormRules<TagForm> = {
  name: [
    {
      required: true,
      validator: (_rule, value: string, callback) => {
        if (!value || !value.trim()) {
          callback(new Error('请输入标签名称'))
          return
        }
        callback()
      },
      trigger: ['blur', 'change']
    }
  ]
}

const filteredTags = computed(() => {
  const query = searchQuery.value.trim().toLowerCase()
  if (!query) return tags.value
  return tags.value.filter((tag) => {
    const name = tag.name.toLowerCase()
    const category = (tag.category || '').toLowerCase()
    return name.includes(query) || category.includes(query)
  })
})

const pagedTags = computed(() => {
  const start = (page.value - 1) * pageSize.value
  return filteredTags.value.slice(start, start + pageSize.value)
})

watch(searchQuery, () => {
  page.value = 1
})

async function loadTags() {
  const token = loadGate.begin()
  loading.value = true
  loadError.value = ''
  try {
    const response = await api.get<Tag[]>('/api/tags')
    if (!loadGate.isLatest(token)) return
    tags.value = response.data
  } catch (err) {
    if (loadGate.isLatest(token)) {
      loadError.value = getApiErrorMessage(err, '加载标签失败')
      ElMessage.error(loadError.value)
    }
  } finally {
    if (loadGate.isLatest(token)) loading.value = false
  }
}

function showCreateDialog() {
  isEditing.value = false
  editingId.value = null
  tagForm.name = ''
  tagForm.category = ''
  dialogVisible.value = true
}

function editTag(tag: Tag) {
  isEditing.value = true
  editingId.value = tag.id
  tagForm.name = tag.name
  tagForm.category = tag.category || ''
  dialogVisible.value = true
}

function resetValidation() {
  formRef.value?.clearValidate()
}

async function saveTag() {
  if (!formRef.value || saving.value) return
  const valid = await formRef.value.validate().catch(() => false)
  if (!valid) return

  saving.value = true
  try {
    const payload = {
      name: tagForm.name.trim(),
      category: tagForm.category || null
    }

    if (isEditing.value && editingId.value) {
      await api.put(`/api/tags/${editingId.value}`, payload)
      ElMessage.success('标签更新成功')
    } else {
      await api.post('/api/tags', payload)
      ElMessage.success('标签创建成功')
    }

    dialogVisible.value = false
    await loadTags()
  } catch (error: unknown) {
    ElMessage.error(getApiErrorMessage(error, isEditing.value ? '更新失败' : '创建失败'))
  } finally {
    saving.value = false
  }
}

async function deleteTag(id: string) {
  try {
    await ElMessageBox.confirm('确定删除此标签？删除后不可恢复。', '确认删除', {
      type: 'warning'
    })
    await api.delete(`/api/tags/${id}`)
    ElMessage.success('删除成功')
    await loadTags()
  } catch (error: unknown) {
    if (!isConfirmDismissed(error)) {
      ElMessage.error(getApiErrorMessage(error, '删除失败'))
    }
  }
}

onMounted(loadTags)
onBeforeUnmount(() => loadGate.invalidate())
</script>

<style scoped>
.list-error-alert {
  margin-bottom: 12px;
}

.tag-identity {
  display: flex;
  align-items: center;
  gap: 10px;
}

.create-btn {
  padding: 12px 24px;
  font-weight: 600;
}

.tag-cover {
  width: 40px;
  height: 40px;
  border-radius: 8px;
  object-fit: cover;
}

.cover-empty {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 36px;
  height: 36px;
  border-radius: 8px;
  background: var(--bg-placeholder);
  color: var(--text-muted);
  font-size: 15px;
}

.tag-name {
  font-weight: 600;
  color: var(--text-primary);
}

.category-tag {
  text-transform: capitalize;
}

.no-category {
  color: var(--text-muted);
}

.track-count {
  font-family: 'SF Mono', monospace;
  color: var(--text-secondary);
}

.date {
  color: var(--text-muted);
  font-size: 13px;
}
</style>
