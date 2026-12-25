<template>
  <el-container class="admin-layout">
    <button
      v-if="mobileNavOpen"
      type="button"
      class="sidebar-backdrop"
      aria-label="关闭导航菜单"
      @click="closeMobileNav"
    ></button>

    <el-aside
      id="admin-sidebar"
      width="240px"
      class="sidebar"
      :class="{ 'is-mobile-open': mobileNavOpen }"
      aria-label="管理后台主导航"
      :inert="isMobile && !mobileNavOpen"
      :aria-hidden="isMobile && !mobileNavOpen"
    >
      <div class="logo">
        <div class="logo-icon">
          <el-icon><Headset /></el-icon>
        </div>
        <span class="logo-text">Follow Admin</span>
      </div>
      <el-menu
        :default-active="activeMenu"
        router
        class="sidebar-menu"
        @select="closeMobileNav"
      >
        <el-tooltip content="仪表盘" placement="right" :disabled="!isTabletCollapsed">
          <el-menu-item index="/" aria-label="仪表盘">
            <el-icon><DataAnalysis /></el-icon>
            <span>仪表盘</span>
          </el-menu-item>
        </el-tooltip>
        <el-tooltip content="曲目管理" placement="right" :disabled="!isTabletCollapsed">
          <el-menu-item index="/tracks" aria-label="曲目管理">
            <el-icon><Headset /></el-icon>
            <span>曲目管理</span>
          </el-menu-item>
        </el-tooltip>
        <el-tooltip v-if="capabilities.direct" content="曲库同步" placement="right" :disabled="!isTabletCollapsed">
          <el-menu-item index="/tracks/library-sync" aria-label="曲库同步">
            <el-icon><FolderOpened /></el-icon>
            <span>曲库同步</span>
          </el-menu-item>
        </el-tooltip>
        <el-tooltip v-else-if="capabilities.loaded" content="导入任务" placement="right" :disabled="!isTabletCollapsed">
          <el-menu-item index="/tracks/imports" aria-label="导入任务">
            <el-icon><FolderOpened /></el-icon>
            <span>导入任务</span>
          </el-menu-item>
        </el-tooltip>
        <el-tooltip content="艺术家" placement="right" :disabled="!isTabletCollapsed">
          <el-menu-item index="/artists" aria-label="艺术家">
            <el-icon><User /></el-icon>
            <span>艺术家</span>
          </el-menu-item>
        </el-tooltip>
        <el-tooltip content="专辑" placement="right" :disabled="!isTabletCollapsed">
          <el-menu-item index="/albums" aria-label="专辑">
            <el-icon><Collection /></el-icon>
            <span>专辑</span>
          </el-menu-item>
        </el-tooltip>
        <el-tooltip content="标签管理" placement="right" :disabled="!isTabletCollapsed">
          <el-menu-item index="/tags" aria-label="标签管理">
            <el-icon><PriceTag /></el-icon>
            <span>标签管理</span>
          </el-menu-item>
        </el-tooltip>
        <el-tooltip content="音频缓存" placement="right" :disabled="!isTabletCollapsed">
          <el-menu-item index="/audio-cache" aria-label="音频缓存">
            <el-icon><Coin /></el-icon>
            <span>音频缓存</span>
          </el-menu-item>
        </el-tooltip>
        <el-tooltip content="用户管理" placement="right" :disabled="!isTabletCollapsed">
          <el-menu-item index="/users" aria-label="用户管理">
            <el-icon><UserFilled /></el-icon>
            <span>用户管理</span>
          </el-menu-item>
        </el-tooltip>
      </el-menu>

      <div class="sidebar-footer">
        <span>© 2026 Follow Music</span>
      </div>
    </el-aside>

    <el-container class="main-container" :inert="isMobile && mobileNavOpen">
      <el-header class="header">
        <div class="header-left">
          <el-button
            text
            class="mobile-menu-button"
            aria-label="打开导航菜单"
            aria-controls="admin-sidebar"
            :aria-expanded="mobileNavOpen"
            ref="menuButton"
            @click="openMobileNav"
          >
            <el-icon><Expand /></el-icon>
          </el-button>
          <span class="page-title">{{ pageTitle }}</span>
        </div>
        <div class="header-right">
          <el-tooltip :content="themeToggleLabel" placement="bottom">
            <button
              type="button"
              class="theme-toggle-btn"
              :aria-label="themeToggleLabel"
              :aria-pressed="!isDark"
              @click="toggleTheme()"
            >
              <el-icon>
                <Sunny v-if="isDark" />
                <Moon v-else />
              </el-icon>
            </button>
          </el-tooltip>

          <el-dropdown @command="handleCommand">
            <button type="button" class="user-info" aria-label="用户菜单">
              <el-avatar :size="36" class="user-avatar">
                {{ authStore.user?.username?.charAt(0)?.toUpperCase() }}
              </el-avatar>
              <span class="user-details">
                <span class="username">{{ authStore.user?.username }}</span>
                <span class="user-role">管理员</span>
              </span>
              <el-icon class="dropdown-icon"><ArrowDown /></el-icon>
            </button>
            <template #dropdown>
              <el-dropdown-menu>
                <el-dropdown-item command="changePassword">
                  <el-icon><Lock /></el-icon>
                  修改密码
                </el-dropdown-item>
                <el-dropdown-item command="sessions">
                  <el-icon><Monitor /></el-icon>
                  在线会话
                </el-dropdown-item>
                <el-dropdown-item divided command="logout">
                  <el-icon><SwitchButton /></el-icon>
                  退出登录
                </el-dropdown-item>
              </el-dropdown-menu>
            </template>
          </el-dropdown>
        </div>
      </el-header>

      <el-main class="main-content">
        <div
          v-if="!capabilities.loaded && capabilities.loadError"
          class="inline-notice inline-notice--danger layout-capabilities-banner"
          role="alert"
        >
          <span>{{ capabilities.loadError }}</span>
          <el-button text @click="capabilities.load()">重试</el-button>
        </div>
        <router-view />
      </el-main>
    </el-container>

    <el-dialog
      v-model="passwordDialogVisible"
      title="修改密码"
      width="min(460px, calc(100vw - 32px))"
      :close-on-click-modal="false"
      :close-on-press-escape="!passwordSubmitting"
      :show-close="!passwordSubmitting"
      @closed="resetPasswordForm"
    >
      <el-form
        ref="passwordFormRef"
        :model="passwordForm"
        :rules="passwordRules"
        label-position="top"
        :disabled="passwordSubmitting"
        @submit.prevent="submitPasswordChange"
      >
        <el-form-item label="当前密码" prop="currentPassword">
          <el-input
            v-model="passwordForm.currentPassword"
            type="password"
            show-password
            autocomplete="current-password"
            placeholder="请输入当前密码"
          />
        </el-form-item>
        <el-form-item label="新密码" prop="newPassword">
          <el-input
            v-model="passwordForm.newPassword"
            type="password"
            show-password
            autocomplete="new-password"
            placeholder="6–128 个字符，不能包含空白字符"
          />
        </el-form-item>
        <el-form-item label="确认新密码" prop="confirmPassword">
          <el-input
            v-model="passwordForm.confirmPassword"
            type="password"
            show-password
            autocomplete="new-password"
            placeholder="请再次输入新密码"
          />
        </el-form-item>
      </el-form>
      <p class="dialog-hint">
        修改密码后，除当前浏览器外的其他已登录设备将会自动下线。若当前为环境变量配置的初始管理员，请修改部署配置后重启服务。
      </p>
      <template #footer>
        <el-button :disabled="passwordSubmitting" @click="passwordDialogVisible = false">取消</el-button>
        <el-button type="primary" :loading="passwordSubmitting" @click="submitPasswordChange">确认修改</el-button>
      </template>
    </el-dialog>

    <el-dialog
      v-model="sessionsDialogVisible"
      title="在线会话"
      width="min(780px, calc(100vw - 32px))"
      :close-on-click-modal="false"
      :close-on-press-escape="!sessionsBusy"
      :show-close="!sessionsBusy"
    >
      <p v-if="sessionsError" class="inline-notice inline-notice--danger" role="alert">{{ sessionsError }}</p>
      <el-table
        v-loading="sessionsLoading"
        :data="sessions"
        row-key="id"
        empty-text="暂无活跃会话"
        max-height="min(50dvh, 420px)"
      >
        <el-table-column label="设备 / 客户端" min-width="200">
          <template #default="{ row }">
            <div class="session-device">
              <strong>{{ row.deviceName || formatClientType(row.clientType) }}</strong>
              <el-tag v-if="row.isCurrent" size="small" type="success">当前会话</el-tag>
              <span v-else-if="row.clientType" class="session-meta">{{ formatClientType(row.clientType) }}</span>
            </div>
          </template>
        </el-table-column>
        <el-table-column label="来源 IP" width="150">
          <template #default="{ row }">
            <span class="session-mono">{{ row.ipAddress || '—' }}</span>
          </template>
        </el-table-column>
        <el-table-column label="最近活跃" width="165">
          <template #default="{ row }">
            <span class="session-meta">{{ formatDateTime(row.lastUsedAt, 'full') }}</span>
          </template>
        </el-table-column>
        <el-table-column label="过期时间" width="165">
          <template #default="{ row }">
            <span class="session-meta">{{ formatDateTime(row.expiresAt, 'full') }}</span>
          </template>
        </el-table-column>
        <el-table-column label="操作" width="90" fixed="right">
          <template #default="{ row }">
            <el-button
              link
              type="danger"
              :loading="revokingSessionId === row.id"
              :disabled="Boolean(revokingSessionId) || loggingOutAll"
              @click="revokeSession(row)"
            >
              下线
            </el-button>
          </template>
        </el-table-column>
      </el-table>
      <template #footer>
        <el-button :loading="sessionsLoading" :disabled="sessionsBusy" @click="loadSessions">刷新</el-button>
        <el-button type="danger" plain :loading="loggingOutAll" :disabled="sessionsLoading || Boolean(revokingSessionId)" @click="logoutAllSessions">
          全部设备下线
        </el-button>
        <el-button :disabled="sessionsBusy" @click="sessionsDialogVisible = false">关闭</el-button>
      </template>
    </el-dialog>
  </el-container>
</template>

<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { ElMessage, ElMessageBox, type FormInstance, type FormRules } from 'element-plus'
import api from '@/api'
import { useAuthStore } from '@/stores/auth'
import { useCapabilitiesStore } from '@/stores/capabilities'
import type { SessionInfo } from '@/types/music'
import { getApiErrorMessage } from '@/utils/apiError'
import { isConfirmDismissed } from '@/utils/confirm'
import { formatDateTime } from '@/utils/formatters'
import { createLatestRequestGate } from '@/utils/latestRequest'
import { useTheme } from '@/utils/theme'
import { validatePassword } from '@/utils/userCredentials'
import {
  DataAnalysis,
  Headset,
  User,
  Collection,
  Coin,
  UserFilled,
  ArrowDown,
  SwitchButton,
  PriceTag,
  Expand,
  FolderOpened,
  Sunny,
  Moon,
  Lock,
  Monitor
} from '@element-plus/icons-vue'

const route = useRoute()
const router = useRouter()
const authStore = useAuthStore()
const capabilities = useCapabilitiesStore()
const { isDark, toggleTheme } = useTheme()

const mobileNavOpen = ref(false)
const mobileQuery = window.matchMedia('(max-width: 767px)')
const tabletQuery = window.matchMedia('(max-width: 1023px) and (min-width: 768px)')
const isMobile = ref(mobileQuery.matches)
const isTabletCollapsed = ref(tabletQuery.matches)
const menuButton = ref<{ $el: HTMLElement } | null>(null)

const themeToggleLabel = computed(() => (isDark.value ? '切换到浅色模式' : '切换到深色模式'))

function updateMobileLayout(event: MediaQueryListEvent) {
  isMobile.value = event.matches
  if (!event.matches) mobileNavOpen.value = false
}

function updateTabletLayout(event: MediaQueryListEvent) {
  isTabletCollapsed.value = event.matches
}

async function openMobileNav() {
  mobileNavOpen.value = true
  await nextTick()
  document.querySelector<HTMLElement>('#admin-sidebar [role=menuitem]')?.focus()
}

const activeMenu = computed(() => (
  typeof route.meta.activeMenu === 'string' ? route.meta.activeMenu : route.path
))

const pageTitle = computed(() => (
  typeof route.meta.title === 'string' ? route.meta.title : '管理后台'
))

const passwordDialogVisible = ref(false)
const passwordSubmitting = ref(false)
const passwordFormRef = ref<FormInstance>()
const passwordForm = reactive({
  currentPassword: '',
  newPassword: '',
  confirmPassword: ''
})
const passwordRules: FormRules<typeof passwordForm> = {
  currentPassword: [{ required: true, message: '请输入当前密码', trigger: 'blur' }],
  newPassword: [{
    validator: (_rule, value: string, callback) => {
      const error = validatePassword(value)
      callback(error ? new Error(error) : undefined)
    },
    trigger: ['blur', 'change']
  }],
  confirmPassword: [{
    validator: (_rule, value: string, callback) => {
      if (!value) {
        callback(new Error('请再次输入新密码'))
        return
      }
      if (value !== passwordForm.newPassword) {
        callback(new Error('两次输入的新密码不一致'))
        return
      }
      callback()
    },
    trigger: ['blur', 'change']
  }]
}

const sessionsDialogVisible = ref(false)
const sessionsLoading = ref(false)
const sessionsError = ref('')
const sessions = ref<SessionInfo[]>([])
const revokingSessionId = ref<string | null>(null)
const loggingOutAll = ref(false)
const sessionsBusy = computed(() => Boolean(revokingSessionId.value) || loggingOutAll.value)
const sessionsGate = createLatestRequestGate()

function formatClientType(clientType?: string | null): string {
  switch (clientType?.toLowerCase()) {
    case 'cookie':
      return '网页管理后台'
    case 'body':
      return '客户端应用'
    default:
      return clientType || '未知设备'
  }
}

function resetPasswordForm() {
  passwordForm.currentPassword = ''
  passwordForm.newPassword = ''
  passwordForm.confirmPassword = ''
  passwordFormRef.value?.clearValidate()
}

async function submitPasswordChange() {
  if (!passwordFormRef.value || passwordSubmitting.value) return
  const valid = await passwordFormRef.value.validate().catch(() => false)
  if (!valid) return

  passwordSubmitting.value = true
  try {
    await api.post('/api/auth/change-password', {
      currentPassword: passwordForm.currentPassword,
      newPassword: passwordForm.newPassword
    })
    ElMessage.success('密码已修改，其他设备已退出')
    passwordDialogVisible.value = false
  } catch (error) {
    ElMessage.error(getApiErrorMessage(error, '修改密码失败'))
  } finally {
    passwordSubmitting.value = false
  }
}

async function loadSessions() {
  const token = sessionsGate.begin()
  sessionsLoading.value = true
  sessionsError.value = ''
  try {
    const response = await api.get<{ code: number; data: SessionInfo[] }>('/api/auth/sessions')
    if (!sessionsGate.isLatest(token)) return
    sessions.value = Array.isArray(response.data?.data) ? response.data.data : []
  } catch (error) {
    if (sessionsGate.isLatest(token)) {
      sessionsError.value = getApiErrorMessage(error, '加载在线会话失败')
    }
  } finally {
    if (sessionsGate.isLatest(token)) sessionsLoading.value = false
  }
}

async function revokeSession(session: SessionInfo) {
  try {
    await ElMessageBox.confirm(
      session.isCurrent
        ? '下线当前会话后需要重新登录，是否继续？'
        : `确定强制下线设备「${session.deviceName || session.clientType || '未知设备'}」？`,
      '下线会话',
      { type: 'warning', confirmButtonText: '确认下线' }
    )
  } catch {
    return
  }

  revokingSessionId.value = session.id
  try {
    await api.delete(`/api/auth/sessions/${session.id}`)
    if (session.isCurrent) {
      sessionsDialogVisible.value = false
      authStore.expireSession()
      await router.push('/login')
      return
    }
    ElMessage.success('会话已下线')
    await loadSessions()
  } catch (error) {
    ElMessage.error(getApiErrorMessage(error, '下线会话失败'))
  } finally {
    revokingSessionId.value = null
  }
}

async function logoutAllSessions() {
  try {
    await ElMessageBox.confirm(
      '将退出包括当前浏览器在内的所有已登录设备，是否继续？',
      '全部设备下线',
      { type: 'warning', confirmButtonText: '确认下线' }
    )
  } catch {
    return
  }

  loggingOutAll.value = true
  try {
    await api.post('/api/auth/logout-all')
    sessionsDialogVisible.value = false
    authStore.expireSession()
    ElMessage.success('已退出所有设备')
    await router.push('/login')
  } catch (error) {
    if (!isConfirmDismissed(error)) {
      ElMessage.error(getApiErrorMessage(error, '操作失败'))
    }
  } finally {
    loggingOutAll.value = false
  }
}

async function handleCommand(command: string) {
  if (command === 'changePassword') {
    resetPasswordForm()
    passwordDialogVisible.value = true
    return
  }
  if (command === 'sessions') {
    sessionsDialogVisible.value = true
    void loadSessions()
    return
  }
  if (command === 'logout') {
    try {
      await authStore.logout()
      await router.push('/login')
    } catch {
      ElMessage.error('退出失败，请检查网络后重试')
    }
  }
}

function closeMobileNav() {
  const wasOpen = mobileNavOpen.value
  mobileNavOpen.value = false
  if (wasOpen) void nextTick(() => menuButton.value?.$el.focus())
}

function handleKeydown(event: KeyboardEvent) {
  if (event.key === 'Escape') {
    closeMobileNav()
  }
}

watch(() => route.path, closeMobileNav)

onMounted(() => {
  window.addEventListener('keydown', handleKeydown)
  mobileQuery.addEventListener('change', updateMobileLayout)
  tabletQuery.addEventListener('change', updateTabletLayout)
})

onBeforeUnmount(() => {
  sessionsGate.invalidate()
  window.removeEventListener('keydown', handleKeydown)
  mobileQuery.removeEventListener('change', updateMobileLayout)
  tabletQuery.removeEventListener('change', updateTabletLayout)
})
</script>

<style scoped>
.admin-layout {
  height: 100vh;
  height: 100dvh;
  overflow: hidden;
  background: var(--bg-page-ambient);
  color: var(--text-primary);
  position: relative;
}

.sidebar-backdrop {
  display: none;
}

/* Sidebar */
.sidebar {
  background: var(--bg-sidebar);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
  display: flex;
  flex-direction: column;
  border-right: 1px solid var(--border-color);
  overflow: hidden;
  box-shadow: var(--shadow-md);
  position: relative;
  z-index: 2;
}

.logo {
  height: 72px;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 12px;
  border-bottom: 1px solid var(--border-subtle);
  background: transparent;
  padding: 16px 0;
}

.logo-icon {
  width: 48px;
  height: 48px;
  background: var(--primary-gradient);
  border-radius: 14px;
  display: flex;
  align-items: center;
  justify-content: center;
  font-size: 22px;
  color: #ffffff;
  box-shadow: var(--shadow-primary);
}

.logo-text {
  color: var(--text-primary);
  font-size: 20px;
  font-weight: 700;
  letter-spacing: 0.6px;
}

/* Sidebar Menu */
.sidebar-menu {
  flex: 1;
  border: none;
  background: transparent;
  padding: 16px 12px;
  overflow-y: auto;
}

.sidebar-menu :deep(.el-menu-item) {
  height: 48px;
  line-height: 48px;
  margin-bottom: 6px;
  border: 1px solid transparent;
  border-radius: 12px;
  color: var(--text-secondary);
  background: transparent;
  transition:
    color 0.25s ease,
    background-color 0.25s ease,
    box-shadow 0.25s ease,
    transform 0.25s ease;
}

.sidebar-menu :deep(.el-menu-item:hover) {
  background: var(--bg-surface-hover);
  border-color: var(--border-color);
  color: var(--text-primary);
  transform: translateX(2px);
}

.sidebar-menu :deep(.el-menu-item.is-active) {
  background: var(--primary-gradient);
  border-color: transparent;
  color: #ffffff;
  box-shadow: var(--shadow-primary);
  transform: translateX(4px);
}

.sidebar-menu :deep(.el-menu-item:focus-visible) {
  outline: 2px solid var(--focus-ring);
  outline-offset: -2px;
}

.sidebar-menu :deep(.el-menu-item .el-icon) {
  font-size: 18px;
  margin-right: 10px;
}

.sidebar-footer {
  padding: 20px 16px;
  text-align: center;
  color: var(--text-muted);
  font-size: 12px;
  border-top: 1px solid var(--border-subtle);
  background: transparent;
}

/* Main Container */
.main-container {
  display: flex;
  flex-direction: column;
  background: transparent;
  overflow: hidden;
  position: relative;
  flex: 1;
  min-width: 0;
}

/* Header */
.header {
  height: 72px;
  background: var(--bg-header);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
  border: none;
  border-bottom: 1px solid var(--border-color);
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 0 24px;
  box-shadow: var(--shadow-sm);
  position: relative;
  z-index: 1;
}

.header-left {
  display: flex;
  align-items: center;
  min-width: 0;
}

.mobile-menu-button {
  display: none;
  width: 44px;
  height: 44px;
  margin-right: 8px;
  color: var(--text-primary);
  font-size: 22px;
}

.page-title {
  font-size: 20px;
  font-weight: 600;
  color: var(--text-primary);
  margin: 0;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.header-right {
  display: flex;
  align-items: center;
  gap: 12px;
}

.theme-toggle-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 44px;
  height: 44px;
  padding: 0;
  border-radius: 12px;
  background: var(--bg-surface);
  border: 1px solid var(--border-color);
  color: var(--text-primary);
  font-size: 18px;
  cursor: pointer;
  transition:
    background-color var(--transition-fast),
    border-color var(--transition-fast),
    color var(--transition-fast);
}

.theme-toggle-btn:hover {
  background: var(--bg-surface-hover);
  border-color: var(--border-strong);
}

.theme-toggle-btn:focus-visible,
.user-info:focus-visible {
  outline: 2px solid var(--focus-ring);
  outline-offset: 2px;
}

.user-info {
  display: inline-flex;
  align-items: center;
  gap: 12px;
  cursor: pointer;
  padding: 6px 12px;
  min-height: 44px;
  border-radius: 12px;
  font: inherit;
  color: var(--text-primary);
  text-align: left;
  transition:
    background-color var(--transition-fast),
    border-color var(--transition-fast);
  background: var(--bg-surface);
  border: 1px solid var(--border-color);
}

.user-info:hover {
  background: var(--bg-surface-hover);
  border-color: var(--border-strong);
}

.user-avatar {
  background: var(--primary-gradient);
  color: #ffffff;
  font-weight: 600;
  box-shadow: 0 2px 8px rgba(102, 126, 234, 0.3);
}

.user-details {
  display: flex;
  flex-direction: column;
}

.username {
  font-weight: 600;
  color: var(--text-primary);
  font-size: 14px;
  line-height: 1.3;
}

.user-role {
  font-size: 12px;
  color: var(--text-muted);
  line-height: 1.3;
}

.dropdown-icon {
  color: var(--text-muted);
  font-size: 12px;
}

/* Main Content */
.main-content {
  flex: 1;
  min-height: 0;
  padding: 24px;
  overflow-y: auto;
  background: transparent;
  position: relative;
  z-index: 1;
}

.layout-capabilities-banner {
  margin-bottom: 16px;
}

@media (max-width: 1023px) {
  .sidebar {
    width: 72px !important;
    transition: width var(--transition-normal), transform var(--transition-normal);
  }

  .logo {
    gap: 0;
  }

  .logo-icon {
    width: 44px;
    height: 44px;
  }

  .logo-text,
  .sidebar-menu :deep(.el-menu-item span),
  .sidebar-footer {
    display: none;
  }

  .sidebar-menu {
    padding: 16px 8px;
  }

  .sidebar-menu :deep(.el-menu-item) {
    justify-content: center;
    padding: 0 !important;
  }

  .sidebar-menu :deep(.el-menu-item:hover),
  .sidebar-menu :deep(.el-menu-item.is-active) {
    transform: none;
  }

  .sidebar-menu :deep(.el-menu-item .el-icon) {
    margin-right: 0;
  }
}

@media (max-width: 767px) {
  .sidebar {
    position: fixed;
    inset: 0 auto 0 0;
    z-index: 4;
    width: min(280px, 86vw) !important;
    transform: translateX(-105%);
  }

  .sidebar.is-mobile-open {
    transform: translateX(0);
  }

  .sidebar-backdrop {
    position: fixed;
    inset: 0;
    z-index: 3;
    display: block;
    width: 100%;
    height: 100%;
    padding: 0;
    border: 0;
    background: rgba(4, 8, 24, 0.58);
    cursor: default;
  }

  .logo {
    gap: 12px;
  }

  .logo-text,
  .sidebar-menu :deep(.el-menu-item span),
  .sidebar-footer {
    display: initial;
  }

  .sidebar-footer {
    display: block;
  }

  .sidebar-menu {
    padding: 16px 12px;
  }

  .sidebar-menu :deep(.el-menu-item) {
    justify-content: flex-start;
    padding: 0 20px !important;
  }

  .sidebar-menu :deep(.el-menu-item .el-icon) {
    margin-right: 10px;
  }

  .mobile-menu-button {
    display: inline-flex;
  }

  .header {
    padding: 0 12px;
  }

  .main-content {
    padding: 16px;
  }

  .page-title {
    font-size: 18px;
  }

  .header-right {
    gap: 8px;
  }

  .user-info {
    gap: 8px;
    padding: 6px 8px;
  }

  .user-role {
    display: none;
  }
}

@media (max-width: 479px) {
  .user-details,
  .dropdown-icon {
    display: none;
  }
}

.dialog-hint {
  margin: 0;
  color: var(--text-secondary);
  font-size: 12px;
  line-height: 1.6;
}

.session-device {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
}

.session-meta {
  color: var(--text-secondary);
  font-size: 12px;
}

.session-mono {
  color: var(--text-primary);
  font: 12px/1.4 'SF Mono', ui-monospace, monospace;
}
</style>
