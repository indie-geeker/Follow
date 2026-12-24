<template>
  <div class="users-view admin-list-page">
    <div class="page-header">
      <div class="header-left">
        <p class="page-subtitle">管理系统用户</p>
      </div>
      <div class="header-actions">
        <el-button :icon="Ticket" @click="openInvitationsDialog">
          邀请记录
        </el-button>
        <el-button type="primary" :icon="Plus" class="invite-button" @click="openInviteDialog">
          邀请用户
        </el-button>
      </div>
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
          <el-button link type="primary" @click="loadUsers">重试</el-button>
        </template>
      </el-alert>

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
        <el-button native-type="button" :icon="Refresh" :loading="loading" @click="loadUsers">刷新</el-button>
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

    <el-dialog v-model="resetVisible" :title="resetCompleted ? '成员密码已重置' : '重置成员密码'" width="min(520px, calc(100vw - 32px))"
      :close-on-click-modal="false" :show-close="!resetBusy" :close-on-press-escape="!resetBusy"
      @closed="resetPasswordDialogState">
      <p v-if="resetCompleted">
        <strong>{{ resetUser?.username }}</strong> 的密码已重置，所有旧设备均已退出。请确认已复制下方临时密码再关闭窗口。
      </p>
      <p v-else>{{ resetUser?.username }} 的所有设备将在重置后退出。请复制临时密码并安全交付给成员。</p>
      <el-input v-model="resetPassword" aria-label="新临时密码" autocomplete="new-password"
        :type="resetCompleted ? 'text' : 'password'" :show-password="!resetCompleted" :readonly="resetCompleted" :disabled="resetBusy">
        <template #append>
          <el-button v-if="!resetCompleted" :icon="Refresh" :disabled="resetBusy" aria-label="生成临时密码" @click="resetPassword = generateTemporaryPassword()" />
          <el-button :icon="CopyDocument" :disabled="resetBusy" aria-label="复制临时密码" @click="copyPassword(resetPassword)" />
        </template>
      </el-input>
      <template #footer>
        <template v-if="resetCompleted">
          <el-button :icon="CopyDocument" @click="copyPassword(resetPassword)">复制临时密码</el-button>
          <el-button type="primary" @click="resetVisible = false">已复制并关闭</el-button>
        </template>
        <template v-else>
          <el-button :disabled="resetBusy" @click="resetVisible = false">取消</el-button>
          <el-button type="primary" :loading="resetBusy" @click="submitReset">确认重置</el-button>
        </template>
      </template>
    </el-dialog>

    <el-dialog
      v-model="inviteDialogVisible"
      :title="inviteResult ? '一次性邀请已生成' : '邀请家庭成员'"
      width="min(600px, calc(100vw - 32px))"
      append-to-body
      destroy-on-close
      :close-on-click-modal="false"
      :close-on-press-escape="!inviteSubmitting && !inviteResult"
      :show-close="!inviteSubmitting"
      :before-close="handleInviteDialogBeforeClose"
      @closed="resetInviteFlow"
    >
      <template v-if="inviteResult">
        <div class="invitation-result">
          <div class="result-heading">
            <span class="result-kicker">ONE-TIME INVITATION</span>
            <h3>交给家人的入场凭证</h3>
            <p>扫码可直接在 Follow 中打开，也可以复制链接通过可信渠道发送。</p>
          </div>

          <div class="invitation-pass">
            <div class="qr-frame" aria-label="Follow 邀请二维码">
              <QrcodeVue
                :value="invitationDeepLink"
                :size="188"
                level="M"
                foreground="#17213b"
                background="#ffffff"
              />
            </div>
            <div class="pass-details">
              <span class="pass-label">服务器</span>
              <strong>{{ invitationOrigin }}</strong>
              <span class="pass-label">邀请角色</span>
              <strong>{{ inviteResult.role === 'Admin' ? '管理员' : '普通成员' }}</strong>
              <span class="pass-label">有效期至</span>
              <strong>{{ invitationExpiry }}</strong>
              <span v-if="inviteResult.intendedEmail" class="email-chip">
                限 {{ inviteResult.intendedEmail }} 使用
              </span>
            </div>
          </div>

          <div class="one-time-warning" role="status">
            <WarningFilled />
            <div>
              <strong>此邀请密钥仅显示一次</strong>
              <p>关闭窗口后将立即从页面内存中清除，无法再次查看。请先完成复制或扫码。</p>
            </div>
          </div>

          <div class="copy-actions">
            <el-button type="primary" :icon="CopyDocument" @click="copyInvitationText">
              复制完整邀请
            </el-button>
            <el-button :icon="Link" @click="copyInvitationPageUrl">
              复制网页邀请链接
            </el-button>
            <el-button text @click="showManualCopy = !showManualCopy">
              {{ showManualCopy ? '隐藏明文链接' : '手动复制链接' }}
            </el-button>
          </div>

          <el-input
            v-if="showManualCopy"
            :model-value="invitationDeepLink"
            readonly
            aria-label="完整应用邀请链接"
            @focus="($event.target as HTMLInputElement)?.select()"
          />

          <code class="redacted-link">{{ redactedInvitationDeepLink }}</code>
        </div>
      </template>

      <template v-else>
        <div class="invite-brief">
          <div class="invite-brief__icon">
            <UserFilled />
          </div>
          <div>
            <strong>让家人自行设置账号与密码</strong>
            <p>系统只生成短期、单次有效的邀请，家人将在自己的设备上设置密码。</p>
          </div>
        </div>

        <el-form
          ref="inviteFormRef"
          :model="inviteForm"
          :rules="inviteRules"
          label-position="top"
          class="invite-form"
          @submit.prevent="issueInvitation"
        >
          <el-form-item v-if="isNonHttpsAdminOrigin" label="公开 HTTPS 服务器地址" prop="publicOrigin">
            <el-input
              v-model="inviteForm.publicOrigin"
              type="url"
              autocomplete="off"
              placeholder="https://music.example.com"
            />
            <p class="field-hint">当前通过本机 HTTP 访问管理后台，请填写对外提供服务的 HTTPS 域名以生成家人可用的邀请链接与二维码。</p>
          </el-form-item>

          <el-form-item label="指定邮箱（可选）" prop="intendedEmail">
            <el-input
              v-model="inviteForm.intendedEmail"
              type="email"
              autocomplete="off"
              placeholder="family@example.com"
            />
            <p class="field-hint">留空则任何拿到邀请的人都可以填写自己的邮箱。</p>
          </el-form-item>

          <div class="form-grid">
            <el-form-item label="角色" prop="role">
              <el-radio-group v-model="inviteForm.role" class="role-selector">
                <el-radio-button value="Member">普通成员</el-radio-button>
                <el-radio-button value="Admin">管理员</el-radio-button>
              </el-radio-group>
            </el-form-item>

            <el-form-item label="有效期" prop="expiresInHours">
              <el-select v-model="inviteForm.expiresInHours" class="expiry-select">
                <el-option label="24 小时" :value="24" />
                <el-option label="48 小时（推荐）" :value="48" />
                <el-option label="72 小时" :value="72" />
                <el-option label="7 天" :value="168" />
              </el-select>
            </el-form-item>
          </div>
        </el-form>
      </template>

      <template #footer>
        <template v-if="inviteResult">
          <el-button type="primary" @click="inviteDialogVisible = false">已安全交付，关闭</el-button>
        </template>
        <template v-else>
          <el-button :disabled="inviteSubmitting" @click="inviteDialogVisible = false">取消</el-button>
          <el-button type="primary" :loading="inviteSubmitting" @click="issueInvitation">
            生成一次性邀请
          </el-button>
        </template>
      </template>
    </el-dialog>

    <el-dialog
      v-model="invitationsDialogVisible"
      title="邀请记录与撤销"
      width="min(760px, calc(100vw - 32px))"
      append-to-body
    >
      <div class="invitations-toolbar">
        <p class="field-hint">可查看近期生成的家庭成员邀请状态，并随时撤销尚未使用的邀请。</p>
        <el-button size="small" :icon="Refresh" :loading="invitationsLoading" @click="loadInvitations">
          刷新
        </el-button>
      </div>

      <el-alert
        v-if="invitationsError"
        :title="invitationsError"
        type="error"
        show-icon
        :closable="false"
        class="list-error-alert"
      />

      <el-table
        :data="invitationList"
        v-loading="invitationsLoading"
        empty-text="暂无邀请记录"
        max-height="420"
        class="custom-table"
      >
        <el-table-column label="角色" width="110">
          <template #default="{ row }">
            <el-tag :type="row.role === 'Admin' ? 'danger' : 'info'" size="small">
              {{ row.role === 'Admin' ? '管理员' : '普通成员' }}
            </el-tag>
          </template>
        </el-table-column>
        <el-table-column label="限定邮箱" min-width="180">
          <template #default="{ row }">
            <span>{{ row.intendedEmail || '不限' }}</span>
          </template>
        </el-table-column>
        <el-table-column label="状态" width="100">
          <template #default="{ row }">
            <el-tag :type="invitationStatusTagType(row.status)" size="small">
              {{ invitationStatusLabel(row.status) }}
            </el-tag>
          </template>
        </el-table-column>
        <el-table-column label="过期时间" min-width="165">
          <template #default="{ row }">
            <span>{{ formatInvitationExpiry(row.expiresAt) }}</span>
          </template>
        </el-table-column>
        <el-table-column label="操作" width="90" align="right">
          <template #default="{ row }">
            <el-button
              v-if="row.status === 'pending'"
              link
              type="danger"
              :loading="revokingInvitationId === row.id"
              :disabled="Boolean(revokingInvitationId)"
              @click="revokeInvitation(row)"
            >
              撤销
            </el-button>
            <span v-else class="muted-cell">—</span>
          </template>
        </el-table-column>
      </el-table>
    </el-dialog>
  </div>
</template>

<script setup lang="ts">
import { computed, ref, reactive, onMounted, onBeforeUnmount } from 'vue'
import { CopyDocument, Link, Plus, Refresh, Search, Ticket, UserFilled, WarningFilled } from '@element-plus/icons-vue'
import { ElMessage, ElMessageBox, type FormInstance, type FormRules } from 'element-plus'
import QrcodeVue from 'qrcode.vue'
import api, { invitations } from '@/api'
import { createLatestRequestGate } from '@/utils/latestRequest'
import AdminPagination from '@/components/AdminPagination.vue'
import { useAuthStore } from '@/stores/auth'
import type { InvitationIssueResult, InvitationListItem, InvitationRole, InvitationStatus } from '@/types/invitation'
import type { AdminUser, AdminUserPageResponse } from '@/types/music'
import { getApiErrorMessage } from '@/utils/apiError'
import { isConfirmDismissed } from '@/utils/confirm'
import {
  buildInvitationClipboardText,
  buildInvitationDeepLink,
  buildInvitationPageUrl,
  formatInvitationExpiry,
  normalizeInvitationOrigin,
  redactInvitationUrl
} from '@/utils/invitationLink'
import {
  generateTemporaryPassword,
  normalizeEmail,
  validateEmail,
  validatePassword
} from '@/utils/userCredentials'

interface InviteForm {
  publicOrigin: string
  intendedEmail: string
  role: InvitationRole
  expiresInHours: number
}

const authStore = useAuthStore()
const loading = ref(false)
const loadError = ref('')
const users = ref<AdminUser[]>([])
const invitationsDialogVisible = ref(false)
const invitationsLoading = ref(false)
const invitationsError = ref('')
const invitationList = ref<InvitationListItem[]>([])
const revokingInvitationId = ref<string | null>(null)
const searchQuery = ref('')
const appliedSearch = ref('')
const roleFilter = ref<'all' | 'Admin' | 'Member'>('all')
const pagination = reactive({ page: 1, pageSize: 20, total: 0 })
const resetVisible = ref(false)
const resetUser = ref<AdminUser>()
const resetPassword = ref('')
const resetBusy = ref(false)
const resetCompleted = ref(false)
const inviteDialogVisible = ref(false)
const isNonHttpsAdminOrigin = typeof window !== 'undefined' && window.location.protocol !== 'https:'
const lastPublicOrigin = ref('')
const inviteCopied = ref(false)
const showManualCopy = ref(false)

function openReset(user: AdminUser) {
  resetUser.value = user
  resetPassword.value = generateTemporaryPassword()
  resetCompleted.value = false
  resetVisible.value = true
}

function resetPasswordDialogState() {
  resetPassword.value = ''
  resetCompleted.value = false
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
    resetCompleted.value = true
    ElMessage.success('密码已重置，成员的所有设备已退出')
  } catch (error) {
    ElMessage.error(getApiErrorMessage(error, '重置密码失败'))
  } finally {
    resetBusy.value = false
  }
}
const inviteSubmitting = ref(false)
const inviteFormRef = ref<FormInstance>()
const inviteResult = ref<InvitationIssueResult | null>(null)
const invitationOrigin = ref('')
const inviteForm = reactive<InviteForm>({
  publicOrigin: '',
  intendedEmail: '',
  role: 'Member',
  expiresInHours: 48
})

const hasActiveFilters = computed(() => Boolean(appliedSearch.value) || roleFilter.value !== 'all')

const displayedUsers = computed(() => users.value)

const usersRequestGate = createLatestRequestGate()

function isCurrentUser(user: AdminUser): boolean {
  return Boolean(authStore.user?.id && user.id === authStore.user.id)
}

const inviteRules: FormRules<InviteForm> = {
  publicOrigin: [{
    validator: (_rule, value: string, callback) => {
      if (!isNonHttpsAdminOrigin) {
        callback()
        return
      }
      try {
        normalizeInvitationOrigin(value || '')
        callback()
      } catch (err) {
        callback(err instanceof Error ? err : new Error('请输入有效的 HTTPS 服务器地址'))
      }
    },
    trigger: ['blur', 'change']
  }],
  intendedEmail: [{
    validator: (_rule, value: string, callback) => completeValidation(
      value.trim() ? validateEmail(value) : null,
      callback
    ),
    trigger: ['blur', 'change']
  }],
  role: [{ required: true, message: '请选择用户角色', trigger: 'change' }],
  expiresInHours: [{ required: true, message: '请选择邀请有效期', trigger: 'change' }]
}

const invitationDeepLink = computed(() => inviteResult.value
  ? buildInvitationDeepLink(invitationOrigin.value, inviteResult.value.token)
  : '')
const invitationPageUrl = computed(() => inviteResult.value
  ? buildInvitationPageUrl(invitationOrigin.value, inviteResult.value.token)
  : '')
const invitationExpiry = computed(() => inviteResult.value
  ? formatInvitationExpiry(inviteResult.value.expiresAt)
  : '')
const redactedInvitationDeepLink = computed(() =>
  redactInvitationUrl(invitationDeepLink.value)
)

async function loadUsers() {
  const token = usersRequestGate.begin()
  loading.value = true
  loadError.value = ''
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
      loadError.value = getApiErrorMessage(error, '加载用户失败')
      ElMessage.error(loadError.value)
    }
  } finally {
    if (usersRequestGate.isLatest(token)) loading.value = false
  }
}

function invitationStatusLabel(status: InvitationStatus): string {
  switch (status) {
    case 'pending': return '待使用'
    case 'used': return '已使用'
    case 'revoked': return '已撤销'
    case 'expired': return '已过期'
  }
}

function invitationStatusTagType(status: InvitationStatus): 'success' | 'info' | 'warning' | 'danger' {
  switch (status) {
    case 'pending': return 'success'
    case 'used': return 'info'
    case 'revoked': return 'danger'
    case 'expired': return 'warning'
  }
}

function openInvitationsDialog() {
  invitationsDialogVisible.value = true
  void loadInvitations()
}

async function loadInvitations() {
  invitationsLoading.value = true
  invitationsError.value = ''
  try {
    invitationList.value = await invitations.list(50)
  } catch (error) {
    invitationsError.value = getApiErrorMessage(error, '加载邀请记录失败')
  } finally {
    invitationsLoading.value = false
  }
}

async function revokeInvitation(item: InvitationListItem) {
  if (revokingInvitationId.value) return
  try {
    await ElMessageBox.confirm(
      `确定撤销此邀请${item.intendedEmail ? `（${item.intendedEmail}）` : ''}？撤销后对应二维码和链接将立即失效。`,
      '撤销邀请',
      { type: 'warning' }
    )
  } catch (error) {
    if (isConfirmDismissed(error)) return
  }

  revokingInvitationId.value = item.id
  try {
    await invitations.revoke(item.id)
    ElMessage.success('邀请已撤销')
    await loadInvitations()
  } catch (error) {
    ElMessage.error(getApiErrorMessage(error, '撤销邀请失败'))
  } finally {
    revokingInvitationId.value = null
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
  resetInviteFlow()
  inviteDialogVisible.value = true
}

function resetInviteFlow() {
  inviteResult.value = null
  invitationOrigin.value = ''
  inviteCopied.value = false
  showManualCopy.value = false
  inviteForm.publicOrigin = lastPublicOrigin.value
  inviteForm.intendedEmail = ''
  inviteForm.role = 'Member'
  inviteForm.expiresInHours = 48
  inviteFormRef.value?.clearValidate()
}

async function handleInviteDialogBeforeClose(done: () => void) {
  if (inviteSubmitting.value) return
  if (inviteResult.value && !inviteCopied.value) {
    try {
      await ElMessageBox.confirm(
        '该一次性邀请尚未复制，关闭后密钥将被立即清除且无法再次查看。确定关闭？',
        '尚未复制邀请',
        { type: 'warning', confirmButtonText: '仍要关闭', cancelButtonText: '返回复制' }
      )
    } catch {
      return
    }
  }
  done()
}

function fallbackCopyText(value: string): boolean {
  if (typeof document === 'undefined') return false
  const textarea = document.createElement('textarea')
  textarea.value = value
  textarea.setAttribute('readonly', '')
  textarea.style.position = 'fixed'
  textarea.style.opacity = '0'
  document.body.appendChild(textarea)
  textarea.select()
  let copied = false
  try {
    copied = document.execCommand('copy')
  } catch {
    copied = false
  } finally {
    document.body.removeChild(textarea)
  }
  return copied
}

async function copyPassword(password: string) {
  if (!password) return

  try {
    await navigator.clipboard.writeText(password)
    ElMessage.success('临时密码已复制')
  } catch {
    if (fallbackCopyText(password)) {
      ElMessage.success('临时密码已复制')
    } else {
      ElMessage.warning('复制失败，请手动选择密码复制')
    }
  }
}

async function issueInvitation() {
  if (!inviteFormRef.value || inviteSubmitting.value) return

  const isValid = await inviteFormRef.value.validate().catch(() => false)
  if (!isValid) return

  inviteSubmitting.value = true
  try {
    const rawOrigin = isNonHttpsAdminOrigin
      ? inviteForm.publicOrigin
      : window.location.origin
    const origin = normalizeInvitationOrigin(rawOrigin)
    if (isNonHttpsAdminOrigin) {
      lastPublicOrigin.value = origin
    }
    const result = await invitations.issue({
      intendedEmail: inviteForm.intendedEmail.trim()
        ? normalizeEmail(inviteForm.intendedEmail)
        : null,
      role: inviteForm.role,
      expiresInHours: inviteForm.expiresInHours
    })
    invitationOrigin.value = origin
    inviteResult.value = result
    inviteCopied.value = false
    showManualCopy.value = false
    ElMessage.success('一次性邀请已生成')
  } catch (error: unknown) {
    ElMessage.error(getApiErrorMessage(error, '创建邀请失败'))
  } finally {
    inviteSubmitting.value = false
  }
}

async function copyInvitationText() {
  if (!inviteResult.value) return
  const text = buildInvitationClipboardText({
    origin: invitationOrigin.value,
    token: inviteResult.value.token,
    expiresAt: inviteResult.value.expiresAt
  })
  const copied = await copyToClipboard(text, '完整邀请已复制')
  if (copied) inviteCopied.value = true
}

async function copyInvitationPageUrl() {
  if (!inviteResult.value) return
  const copied = await copyToClipboard(invitationPageUrl.value, '网页邀请链接已复制')
  if (copied) inviteCopied.value = true
}

async function copyToClipboard(value: string, successMessage: string): Promise<boolean> {
  try {
    await navigator.clipboard.writeText(value)
    ElMessage.success(successMessage)
    return true
  } catch {
    if (fallbackCopyText(value)) {
      ElMessage.success(successMessage)
      return true
    }
    showManualCopy.value = true
    ElMessage.warning('复制失败，已展开完整链接供手动复制')
    return false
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
.header-actions {
  display: flex;
  gap: 10px;
  align-items: center;
}

.list-error-alert {
  margin-bottom: 12px;
}

.invitations-toolbar {
  display: flex;
  gap: 12px;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 12px;
}

.muted-cell {
  color: var(--text-muted);
}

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
.field-hint {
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

.field-hint {
  width: 100%;
  margin-top: 7px;
}

.expiry-select {
  width: 100%;
}

.invitation-result {
  display: grid;
  gap: 20px;
}

.result-heading {
  text-align: center;
}

.result-kicker {
  display: inline-block;
  margin-bottom: 8px;
  color: var(--text-accent);
  font-size: 10px;
  font-weight: 800;
  letter-spacing: 0.2em;
}

.result-heading h3 {
  margin: 0;
  color: var(--text-primary);
  font-size: 22px;
  letter-spacing: -0.02em;
}

.result-heading p {
  max-width: 460px;
  margin: 8px auto 0;
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.65;
}

.invitation-pass {
  display: grid;
  grid-template-columns: 214px minmax(0, 1fr);
  gap: 20px;
  align-items: center;
  padding: 20px;
  background: var(--bg-surface);
  border: 1px solid var(--border-accent);
  border-radius: 18px;
}

.qr-frame {
  display: grid;
  width: 212px;
  height: 212px;
  place-items: center;
  background: #ffffff;
  border-radius: 16px;
  box-shadow: 0 8px 24px rgba(23, 33, 59, 0.12);
}

.pass-details {
  display: grid;
  gap: 4px;
  min-width: 0;
}

.pass-details strong {
  margin-bottom: 10px;
  overflow: hidden;
  color: var(--text-primary);
  font-size: 14px;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.pass-label {
  color: var(--text-secondary);
  font-size: 10px;
  font-weight: 700;
  letter-spacing: 0.08em;
  text-transform: uppercase;
}

.email-chip {
  justify-self: start;
  max-width: 100%;
  padding: 5px 10px;
  overflow: hidden;
  color: var(--text-accent);
  font-size: 11px;
  text-overflow: ellipsis;
  white-space: nowrap;
  background: rgba(102, 126, 234, 0.14);
  border-radius: 999px;
}

.one-time-warning {
  display: flex;
  gap: 12px;
  align-items: flex-start;
  padding: 14px 16px;
  color: var(--text-primary);
  background: rgba(245, 158, 11, 0.12);
  border: 1px solid rgba(245, 158, 11, 0.35);
  border-radius: 12px;
}

.one-time-warning svg {
  flex: 0 0 20px;
  width: 20px;
  height: 20px;
  margin-top: 2px;
  color: #f59e0b;
}

.one-time-warning strong {
  display: block;
  margin-bottom: 2px;
  font-size: 13px;
}

.one-time-warning p {
  margin: 0;
  color: var(--text-secondary);
  font-size: 12px;
  line-height: 1.55;
}

.copy-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 10px;
  justify-content: center;
}

.redacted-link {
  display: block;
  padding: 10px 12px;
  overflow: hidden;
  color: var(--text-secondary);
  font-size: 12px;
  text-overflow: ellipsis;
  white-space: nowrap;
  background: var(--bg-surface);
  border-radius: 10px;
}

@media (max-width: 640px) {
  .role-filter-select {
    width: 100%;
  }

  .form-grid,
  .invitation-pass {
    grid-template-columns: 1fr;
    gap: 12px;
  }

  .qr-frame {
    margin: 0 auto;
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
