<template>
  <div class="users-view admin-list-page">
    <div class="page-header">
      <div class="header-left">
        <p class="page-subtitle">管理系统用户</p>
      </div>
      <el-button type="primary" :icon="Plus" class="invite-button" @click="openInviteDialog">
        邀请用户
      </el-button>
    </div>

    <el-card class="content-card admin-list-card">
      <form class="list-toolbar users-toolbar" @submit.prevent="handleSearch">
        <el-input
          v-model="searchQuery"
          placeholder="搜索用户名或邮箱"
          aria-label="搜索用户名或邮箱"
          clearable
          :prefix-icon="Search"
          class="list-toolbar__search"
          @clear="handleSearch"
        />
        <el-select
          v-model="roleFilter"
          placeholder="全部角色"
          aria-label="按角色筛选"
          class="role-filter-select"
          @change="handleSearch"
        >
          <el-option label="全部角色" value="all" />
          <el-option label="管理员" value="Admin" />
          <el-option label="普通用户" value="Member" />
        </el-select>
        <el-button native-type="submit" type="primary" :loading="loading">搜索</el-button>
        <el-button native-type="button" @click="resetFilters">重置</el-button>
      </form>

      <el-table
        height="100%"
        :data="displayedUsers"
        v-loading="loading"
        :empty-text="hasActiveFilters ? '没有匹配的用户' : '暂无用户'"
        class="custom-table"
      >
        <el-table-column prop="username" label="用户名" min-width="180">
          <template #default="{ row }">
            <div class="user-cell">
              <div class="user-avatar" :class="{ admin: row.role === 'Admin' }">
                {{ row.username?.charAt(0)?.toUpperCase() }}
              </div>
              <span class="user-name">{{ row.username }}</span>
              <el-tag v-if="isCurrentUser(row)" size="small" type="primary" class="current-user-badge">
                当前账号
              </el-tag>
            </div>
          </template>
        </el-table-column>
        <el-table-column prop="email" label="邮箱" min-width="180">
          <template #default="{ row }">
            <span class="email-text">{{ row.email }}</span>
          </template>
        </el-table-column>
        <el-table-column label="角色" width="120">
          <template #default="{ row }">
            <el-tag :type="row.role === 'Admin' ? 'danger' : 'info'" class="role-tag">
              {{ row.role === 'Admin' ? '管理员' : '普通成员' }}
            </el-tag>
          </template>
        </el-table-column>
        <el-table-column prop="playlistCount" label="播放列表" width="100" align="center">
          <template #default="{ row }">
            <span class="count-badge">{{ row.playlistCount || 0 }}</span>
          </template>
        </el-table-column>
        <el-table-column prop="favoriteCount" label="收藏" width="80" align="center">
          <template #default="{ row }">
            <span class="count-badge">{{ row.favoriteCount || 0 }}</span>
          </template>
        </el-table-column>
        <el-table-column label="操作" width="265">
          <template #default="{ row }">
            <div class="action-buttons">
              <el-button
                link
                type="primary"
                @click="toggleRole(row)"
                :disabled="isCurrentUser(row)"
              >
                {{ row.role === 'Member' ? '设为管理员' : '设为普通成员' }}
              </el-button>
              <el-button v-if="row.role === 'Member'" link type="primary" @click="openReset(row)">
                重置密码
              </el-button>
              <el-button
                link
                type="danger"
                @click="deleteUser(row)"
                :disabled="isCurrentUser(row)"
              >
                删除
              </el-button>
            </div>
          </template>
        </el-table-column>
      </el-table>

      <AdminPagination
        v-model:current-page="pagination.page"
        v-model:page-size="pagination.pageSize"
        :total="pagination.total"
        @current-change="loadUsers"
        @size-change="handlePageSizeChange"
      />
    </el-card>

    <el-dialog v-model="resetVisible" title="重置成员密码" width="min(520px, calc(100vw - 32px))"
      :close-on-click-modal="false" :show-close="!resetBusy" :close-on-press-escape="!resetBusy"
      @closed="resetPassword = ''">
      <p>{{ resetUser?.username }} 的所有设备将在重置后退出。请复制临时密码并安全交付给成员。</p>
      <el-input v-model="resetPassword" aria-label="新临时密码" autocomplete="new-password"
        type="password" show-password :disabled="resetBusy">
        <template #append>
          <el-button :icon="Refresh" aria-label="生成临时密码" @click="resetPassword = generateTemporaryPassword()" />
          <el-button :icon="CopyDocument" aria-label="复制临时密码" @click="copyPassword(resetPassword)" />
        </template>
      </el-input>
      <template #footer>
        <el-button :disabled="resetBusy" @click="resetVisible = false">取消</el-button>
        <el-button type="primary" :loading="resetBusy" @click="submitReset">确认重置</el-button>
      </template>
    </el-dialog>

    <el-dialog
      v-model="inviteDialogVisible"
      title="创建邀请账号"
      width="min(560px, calc(100vw - 32px))"
      append-to-body
      destroy-on-close
      :close-on-click-modal="false"
      @closed="resetInviteForm"
    >
      <div class="invite-brief">
        <div class="invite-brief__icon">
          <UserFilled />
        </div>
        <div>
          <strong>为成员准备一个可立即登录的账号</strong>
          <p>系统暂不发送邮件，请通过安全渠道交付邮箱和临时密码。</p>
        </div>
      </div>

      <el-form
        ref="inviteFormRef"
        :model="inviteForm"
        :rules="inviteRules"
        label-position="top"
        class="invite-form"
        @submit.prevent="createInvitedUser"
      >
        <div class="form-grid">
          <el-form-item label="用户名" prop="username">
            <el-input
              v-model="inviteForm.username"
              maxlength="32"
              autocomplete="off"
              placeholder="例如 family.member"
            />
          </el-form-item>

          <el-form-item label="角色" prop="role">
            <el-radio-group v-model="inviteForm.role" class="role-selector">
              <el-radio-button value="Member">普通成员</el-radio-button>
              <el-radio-button value="Admin">管理员</el-radio-button>
            </el-radio-group>
          </el-form-item>
        </div>

        <el-form-item label="登录邮箱" prop="email">
          <el-input
            v-model="inviteForm.email"
            type="email"
            autocomplete="off"
            placeholder="member@example.com"
          />
        </el-form-item>

        <el-form-item label="临时密码" prop="password">
          <el-input
            v-model="inviteForm.password"
            type="password"
            show-password
            autocomplete="new-password"
            placeholder="6–128 个字符，不能包含空白字符"
          >
            <template #append>
              <el-button :icon="Refresh" aria-label="重新生成临时密码" @click="refreshTemporaryPassword" />
              <el-button :icon="CopyDocument" aria-label="复制临时密码" @click="copyTemporaryPassword" />
            </template>
          </el-input>
          <p class="password-hint">创建后无法再次查看此密码，请先复制并安全交付给用户。</p>
        </el-form-item>
      </el-form>

      <template #footer>
        <el-button :disabled="inviteSubmitting" @click="inviteDialogVisible = false">取消</el-button>
        <el-button type="primary" :loading="inviteSubmitting" @click="createInvitedUser">
          创建账号
        </el-button>
      </template>
    </el-dialog>
  </div>
</template>

<script setup lang="ts">
import { computed, ref, reactive, onMounted, onBeforeUnmount } from 'vue'
import { CopyDocument, Plus, Refresh, Search, UserFilled } from '@element-plus/icons-vue'
import { ElMessage, ElMessageBox, type FormInstance, type FormRules } from 'element-plus'
import api from '@/api'
import { createLatestRequestGate } from '@/utils/latestRequest'
import AdminPagination from '@/components/AdminPagination.vue'
import { useAuthStore } from '@/stores/auth'
import type { AdminUser, AdminUserPageResponse } from '@/types/music'
import { getApiErrorMessage } from '@/utils/apiError'
import { isConfirmDismissed } from '@/utils/confirm'
import {
  generateTemporaryPassword,
  normalizeEmail,
  normalizeUsername,
  validateEmail,
  validatePassword,
  validateUsername
} from '@/utils/userCredentials'

interface InviteForm {
  username: string
  email: string
  password: string
  role: 'Admin' | 'Member'
}

const authStore = useAuthStore()
const loading = ref(false)
const users = ref<AdminUser[]>([])
const searchQuery = ref('')
const appliedSearch = ref('')
const roleFilter = ref<'all' | 'Admin' | 'Member'>('all')
const pagination = reactive({ page: 1, pageSize: 20, total: 0 })
const resetVisible = ref(false)
const resetUser = ref<AdminUser>()
const resetPassword = ref('')
const resetBusy = ref(false)
const inviteDialogVisible = ref(false)

function openReset(user: AdminUser) {
  resetUser.value = user
  resetPassword.value = generateTemporaryPassword()
  resetVisible.value = true
}

async function submitReset() {
  if (!resetUser.value || resetBusy.value) return
  const error = validatePassword(resetPassword.value)
  if (error) {
    ElMessage.warning(error)
    return
  }

  resetBusy.value = true
  try {
    await api.post(`/api/admin/users/${resetUser.value.id}/reset-password`, { password: resetPassword.value })
    ElMessage.success('密码已重置，成员的所有设备已退出')
    resetVisible.value = false
  } catch (error) {
    ElMessage.error(getApiErrorMessage(error, '重置密码失败'))
  } finally {
    resetBusy.value = false
  }
}
const inviteSubmitting = ref(false)
const inviteFormRef = ref<FormInstance>()
const inviteForm = reactive<InviteForm>({
  username: '',
  email: '',
  password: '',
  role: 'Member'
})

const hasActiveFilters = computed(() => Boolean(appliedSearch.value) || roleFilter.value !== 'all')

const displayedUsers = computed(() => users.value)

const usersRequestGate = createLatestRequestGate()

function isCurrentUser(user: AdminUser): boolean {
  return Boolean(authStore.user?.id && user.id === authStore.user.id)
}

const inviteRules: FormRules<InviteForm> = {
  username: [{
    validator: (_rule, value: string, callback) => completeValidation(validateUsername(value), callback),
    trigger: ['blur', 'change']
  }],
  email: [{
    validator: (_rule, value: string, callback) => completeValidation(validateEmail(value), callback),
    trigger: ['blur', 'change']
  }],
  password: [{
    validator: (_rule, value: string, callback) => completeValidation(validatePassword(value), callback),
    trigger: ['blur', 'change']
  }],
  role: [{ required: true, message: '请选择用户角色', trigger: 'change' }]
}

async function loadUsers() {
  const token = usersRequestGate.begin()
  loading.value = true
  try {
    const response = await api.get<AdminUserPageResponse>('/api/admin/users', {
      params: {
        page: pagination.page,
        pageSize: pagination.pageSize,
        search: appliedSearch.value || undefined,
        role: roleFilter.value !== 'all' ? roleFilter.value : undefined
      }
    })
    if (!usersRequestGate.isLatest(token)) return
    users.value = response.data.users
    pagination.total = response.data.totalCount
  } catch (error) {
    if (usersRequestGate.isLatest(token)) {
      ElMessage.error(getApiErrorMessage(error, '加载用户失败'))
    }
  } finally {
    if (usersRequestGate.isLatest(token)) loading.value = false
  }
}

function handleSearch() {
  appliedSearch.value = searchQuery.value.trim()
  pagination.page = 1
  void loadUsers()
}

function resetFilters() {
  searchQuery.value = ''
  appliedSearch.value = ''
  roleFilter.value = 'all'
  pagination.page = 1
  void loadUsers()
}

function handlePageSizeChange(size: number) {
  pagination.pageSize = size
  pagination.page = 1
  void loadUsers()
}

async function toggleRole(user: AdminUser) {
  if (isCurrentUser(user)) return
  const nextRole = user.role === 'Member' ? 'Admin' : 'Member'
  const confirmText = nextRole === 'Admin'
    ? `确定将 ${user.username} 设为管理员？`
    : `确定将管理员 ${user.username} 降级为普通成员？`
  try {
    await ElMessageBox.confirm(confirmText, '确认')
    await api.put(`/api/admin/users/${user.id}/role`, { role: nextRole })
    ElMessage.success('更新成功')
    await loadUsers()
  } catch (e: unknown) {
    if (!isConfirmDismissed(e)) ElMessage.error(getApiErrorMessage(e, '更新失败'))
  }
}

function openInviteDialog() {
  resetInviteForm()
  inviteForm.password = generateTemporaryPassword()
  inviteDialogVisible.value = true
}

function resetInviteForm() {
  inviteForm.username = ''
  inviteForm.email = ''
  inviteForm.password = ''
  inviteForm.role = 'Member'
  inviteFormRef.value?.clearValidate()
}

function refreshTemporaryPassword() {
  inviteForm.password = generateTemporaryPassword()
  inviteFormRef.value?.validateField('password')
}

function copyTemporaryPassword() {
  return copyPassword(inviteForm.password)
}

async function copyPassword(password: string) {
  if (!password) return

  try {
    await navigator.clipboard.writeText(password)
    ElMessage.success('临时密码已复制')
  } catch {
    ElMessage.warning('复制失败，请手动选择密码复制')
  }
}

async function createInvitedUser() {
  if (!inviteFormRef.value || inviteSubmitting.value) return

  const isValid = await inviteFormRef.value.validate().catch(() => false)
  if (!isValid) return

  inviteSubmitting.value = true
  try {
    const response = await api.post('/api/admin/users', {
      username: normalizeUsername(inviteForm.username),
      email: normalizeEmail(inviteForm.email),
      password: inviteForm.password,
      role: inviteForm.role
    })

    if (response.data?.code && response.data.code !== 0) {
      throw new Error(response.data.message || '创建用户失败')
    }

    ElMessage.success(`已创建 ${response.data.username} 的账号`)
    inviteDialogVisible.value = false
    pagination.page = 1
    await loadUsers()
  } catch (error: unknown) {
    ElMessage.error(getApiErrorMessage(error, '创建用户失败'))
  } finally {
    inviteSubmitting.value = false
  }
}

function completeValidation(message: string | null, callback: (error?: Error) => void) {
  callback(message ? new Error(message) : undefined)
}

async function deleteUser(user: AdminUser) {
  if (isCurrentUser(user)) {
    ElMessage.warning('不能删除当前登录账号')
    return
  }

  try {
    await ElMessageBox.confirm(`确定删除用户 ${user.username}？`, '确认')
    await api.delete(`/api/admin/users/${user.id}`)
    ElMessage.success('删除成功')
    if (users.value.length === 1 && pagination.page > 1) {
      pagination.page -= 1
    }
    await loadUsers()
  } catch (error: unknown) {
    if (!isConfirmDismissed(error)) {
      ElMessage.error(getApiErrorMessage(error, '删除失败'))
    }
  }
}

onMounted(loadUsers)
onBeforeUnmount(() => {
  usersRequestGate.invalidate()
})
</script>

<style scoped>
.invite-button {
  min-width: 120px;
  height: 42px;
  border-radius: 12px;
}

.role-filter-select {
  width: 140px;
}

.users-toolbar .el-button {
  margin-left: 0;
}

.invite-brief {
  display: flex;
  gap: 14px;
  align-items: center;
  padding: 16px;
  margin-bottom: 24px;
  color: var(--text-primary);
  background:
    radial-gradient(circle at 88% 10%, rgba(102, 126, 234, 0.2), transparent 42%),
    linear-gradient(135deg, rgba(102, 126, 234, 0.1), rgba(67, 233, 123, 0.08));
  border: 1px solid var(--border-accent);
  border-radius: 14px;
}

.invite-brief__icon {
  display: grid;
  flex: 0 0 44px;
  width: 44px;
  height: 44px;
  place-items: center;
  color: #ffffff;
  background: var(--primary-gradient);
  border-radius: 13px;
  box-shadow: 0 8px 20px rgba(102, 126, 234, 0.28);
}

.invite-brief__icon svg {
  width: 22px;
  height: 22px;
}

.invite-brief strong {
  display: block;
  margin-bottom: 3px;
  font-size: 15px;
}

.invite-brief p,
.password-hint {
  margin: 0;
  color: var(--text-secondary);
  font-size: 12px;
  line-height: 1.6;
}

.form-grid {
  display: grid;
  grid-template-columns: minmax(0, 1fr) 180px;
  gap: 16px;
}

.role-selector {
  display: flex;
  width: 100%;
}

.role-selector :deep(.el-radio-button) {
  flex: 1;
}

.role-selector :deep(.el-radio-button__inner) {
  width: 100%;
}

.password-hint {
  width: 100%;
  margin-top: 7px;
}

@media (max-width: 640px) {
  .role-filter-select {
    width: 100%;
  }

  .form-grid {
    grid-template-columns: 1fr;
    gap: 0;
  }
}

.user-cell {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}

.user-avatar {
  width: 40px;
  height: 40px;
  border-radius: 10px;
  background: var(--gradient-users);
  color: #ffffff;
  display: flex;
  align-items: center;
  justify-content: center;
  font-weight: 600;
  font-size: 16px;
  flex-shrink: 0;
  box-shadow: 0 2px 8px rgba(102, 126, 234, 0.3);
}

.user-avatar.admin {
  background: linear-gradient(135deg, #f5576c 0%, #f093fb 100%);
  box-shadow: 0 2px 8px rgba(245, 87, 108, 0.3);
}

.user-name {
  font-weight: 600;
  color: var(--text-primary);
}

.current-user-badge {
  flex-shrink: 0;
}

.email-text {
  color: var(--text-secondary);
}

.role-tag {
  font-weight: 500;
}

.count-badge {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 24px;
  height: 24px;
  padding: 0 8px;
  background: var(--bg-surface);
  color: var(--text-accent);
  border-radius: 12px;
  font-weight: 600;
  font-size: 13px;
}
</style>
