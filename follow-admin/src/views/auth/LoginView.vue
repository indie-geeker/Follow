<template>
  <div class="login-container">
    <div class="theme-toggle-corner">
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
    </div>

    <!-- Ambient background circles -->
    <div class="bg-circles" aria-hidden="true">
      <div
        v-for="index in 4"
        :key="index"
        class="circle"
        :class="`circle-${index}`"
      ></div>
    </div>

    <!-- Login card -->
    <div class="login-card">
      <!-- Music icon header -->
      <div class="logo-container">
        <div class="logo-icon" aria-hidden="true">
          <svg viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg">
            <path d="M9 18V5l12-2v13" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
            <circle cx="6" cy="18" r="3" stroke="currentColor" stroke-width="2"/>
            <circle cx="18" cy="16" r="3" stroke="currentColor" stroke-width="2"/>
          </svg>
        </div>
      </div>

      <h1 class="title">Follow Music</h1>
      <p class="subtitle">音乐管理后台</p>

      <p v-if="insecureOriginWarning" class="origin-warning" role="alert">
        {{ insecureOriginWarning }}
      </p>
      <p v-else-if="sessionExpiredNotice" class="origin-warning" role="status">
        {{ sessionExpiredNotice }}
      </p>

      <el-form
        ref="formRef"
        :model="form"
        :rules="rules"
        class="login-form"
        @submit.prevent="handleLogin"
      >
        <el-form-item prop="identifier" ref="identifierFormItem" :class="{ shake: identifierShake }">
          <label for="login-identifier" class="sr-only">用户名或邮箱</label>
          <el-input
            id="login-identifier"
            v-model="form.identifier"
            placeholder="请输入用户名或邮箱"
            aria-label="用户名或邮箱"
            autocomplete="username"
            size="large"
            :prefix-icon="User"
            class="custom-input"
            @blur="validateField('identifier')"
          />
        </el-form-item>

        <el-form-item prop="password" ref="passwordFormItem" :class="{ shake: passwordShake }">
          <label for="login-password" class="sr-only">密码</label>
          <el-input
            id="login-password"
            v-model="form.password"
            type="password"
            placeholder="请输入密码"
            aria-label="密码"
            autocomplete="current-password"
            size="large"
            :prefix-icon="Lock"
            show-password
            class="custom-input"
            @blur="validateField('password')"
          />
        </el-form-item>

        <el-form-item class="remember-item">
          <el-checkbox v-model="form.rememberMe">记住账号</el-checkbox>
        </el-form-item>

        <el-form-item class="submit-item">
          <el-button
            type="primary"
            native-type="submit"
            size="large"
            :loading="loading"
            class="login-btn"
          >
            <span v-if="!loading">登 录</span>
          </el-button>
        </el-form-item>
      </el-form>

      <div class="footer-text">
        <span>© 2026 Follow Music. All rights reserved.</span>
      </div>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, ref, reactive, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { ElMessage, type FormInstance } from 'element-plus'
import { User, Lock, Sunny, Moon } from '@element-plus/icons-vue'
import { useAuthStore } from '@/stores/auth'
import { getApiErrorMessage } from '@/utils/apiError'
import {
  loadRememberedIdentifier,
  persistRememberedIdentifier
} from '@/utils/rememberedAccount'
import { useTheme } from '@/utils/theme'

const router = useRouter()
const route = useRoute()
const authStore = useAuthStore()
const { isDark, toggleTheme } = useTheme()
const formRef = ref<FormInstance>()
const loading = ref(false)

const themeToggleLabel = computed(() => (isDark.value ? '切换到浅色模式' : '切换到深色模式'))

const insecureOriginWarning = computed(() => {
  if (typeof window === 'undefined') return ''
  const { protocol, hostname } = window.location
  const isLoopback = hostname === 'localhost' || hostname === '127.0.0.1' || hostname === '[::1]'
  if (protocol === 'http:' && !isLoopback) {
    return '当前通过非 HTTPS 地址访问，浏览器会拒收安全登录 Cookie，请改用 HTTPS 域名或本机 localhost 访问。'
  }
  return ''
})

const sessionExpiredNotice = computed(() =>
  route.query.reason === 'expired' ? '登录会话已过期或已下线，请重新登录。' : ''
)

function safeStorage(): Storage | null {
  try {
    return window.localStorage
  } catch {
    return null
  }
}

// Shake animation state
const identifierShake = ref(false)
const passwordShake = ref(false)
const shakeTimers: Partial<Record<'identifier' | 'password', ReturnType<typeof setTimeout>>> = {}

const storage = safeStorage()
const rememberedIdentifier = storage ? loadRememberedIdentifier(storage) : ''

const form = reactive({
  identifier: rememberedIdentifier,
  password: '',
  rememberMe: Boolean(rememberedIdentifier)
})

watch(() => form.rememberMe, (newValue) => {
  if (!newValue && storage) {
    persistRememberedIdentifier(storage, form.identifier, false)
  }
})

const rules = {
  identifier: [
    { required: true, message: '请输入用户名或邮箱', trigger: 'blur' }
  ],
  password: [
    { required: true, message: '请输入密码', trigger: 'blur' },
    { min: 6, message: '密码至少6位', trigger: 'blur' }
  ]
}

function validateField(field: 'identifier' | 'password') {
  if (!formRef.value) return
  formRef.value.validateField(field, (_valid) => {
    // Validation callback - no action needed
  })
}

function triggerShake(field: 'identifier' | 'password') {
  if (shakeTimers[field]) clearTimeout(shakeTimers[field])
  if (field === 'identifier') {
    identifierShake.value = true
    shakeTimers.identifier = setTimeout(() => { identifierShake.value = false }, 500)
  } else if (field === 'password') {
    passwordShake.value = true
    shakeTimers.password = setTimeout(() => { passwordShake.value = false }, 500)
  }
}

onBeforeUnmount(() => {
  if (shakeTimers.identifier) clearTimeout(shakeTimers.identifier)
  if (shakeTimers.password) clearTimeout(shakeTimers.password)
})

const handleLogin = async () => {
  if (!formRef.value || loading.value) return

  try {
    const valid = await formRef.value.validate()
    if (!valid) return
  } catch (invalidFields: unknown) {
    if (invalidFields && typeof invalidFields === 'object') {
      if ('identifier' in invalidFields) triggerShake('identifier')
      if ('password' in invalidFields) triggerShake('password')
    }
    return
  }

  loading.value = true
  try {
    await authStore.login(form.identifier.trim(), form.password)

    if (storage) {
      persistRememberedIdentifier(storage, form.identifier, form.rememberMe)
    }

    ElMessage.success('登录成功')
    const redirect = typeof route.query.redirect === 'string'
      && route.query.redirect.startsWith('/')
      && !route.query.redirect.startsWith('//')
      ? route.query.redirect
      : '/'
    await router.push(redirect)
  } catch (error: unknown) {
    ElMessage.error(getApiErrorMessage(error, '登录失败'))
    triggerShake('identifier')
    triggerShake('password')
  } finally {
    loading.value = false
  }
}
</script>

<style scoped>
.sr-only {
  position: absolute;
  width: 1px;
  height: 1px;
  padding: 0;
  margin: -1px;
  overflow: hidden;
  clip: rect(0, 0, 0, 0);
  white-space: nowrap;
  border: 0;
}

.login-container {
  min-height: 100vh;
  min-height: 100dvh;
  display: flex;
  align-items: center;
  justify-content: center;
  background: var(--bg-page-ambient);
  color: var(--text-primary);
  position: relative;
  overflow: hidden;
}

.theme-toggle-corner {
  position: fixed;
  top: 20px;
  right: 20px;
  z-index: 3;
}

.theme-toggle-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 44px;
  height: 44px;
  padding: 0;
  border-radius: 12px;
  background: var(--bg-card);
  border: 1px solid var(--border-color);
  color: var(--text-primary);
  font-size: 18px;
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
  box-shadow: var(--shadow-sm);
  cursor: pointer;
  transition:
    background-color var(--transition-fast),
    border-color var(--transition-fast);
}

.theme-toggle-btn:hover {
  background: var(--bg-surface-hover);
  border-color: var(--border-strong);
}

.theme-toggle-btn:focus-visible {
  outline: 2px solid var(--focus-ring);
  outline-offset: 2px;
}

/* Ambient background circles */
.bg-circles {
  position: absolute;
  inset: 0;
  overflow: hidden;
  z-index: 0;
  pointer-events: none;
}

.circle {
  position: absolute;
  border-radius: 50%;
  background: linear-gradient(135deg, rgba(102, 126, 234, 0.24), rgba(118, 75, 162, 0.24));
  filter: blur(40px);
  animation: circleDrift 36s ease-in-out infinite;
}

@keyframes circleDrift {
  0%, 100% { transform: translate3d(0, 0, 0) scale(1); }
  50% { transform: translate3d(6vw, -5vh, 0) scale(1.06); }
}

.circle-1 {
  width: 380px;
  height: 380px;
  top: -100px;
  left: -100px;
}

.circle-2 {
  width: 280px;
  height: 280px;
  top: 50%;
  right: -50px;
  background: linear-gradient(135deg, rgba(236, 72, 153, 0.18), rgba(239, 68, 68, 0.18));
  animation-duration: 42s;
  animation-delay: -10s;
}

.circle-3 {
  width: 240px;
  height: 240px;
  bottom: -50px;
  left: 30%;
  background: linear-gradient(135deg, rgba(34, 211, 238, 0.18), rgba(59, 130, 246, 0.18));
  animation-duration: 34s;
  animation-delay: -18s;
}

.circle-4 {
  width: 320px;
  height: 320px;
  top: 40%;
  left: 10%;
  background: linear-gradient(135deg, rgba(168, 85, 247, 0.16), rgba(236, 72, 153, 0.16));
  animation-duration: 46s;
  animation-delay: -26s;
}

/* Glassmorphism login card */
.login-card {
  width: 420px;
  padding: 48px 40px;
  background: var(--bg-card);
  backdrop-filter: blur(22px);
  -webkit-backdrop-filter: blur(22px);
  border-radius: 24px;
  border: 1px solid var(--border-color);
  box-shadow: var(--shadow-lg);
  z-index: 1;
  animation: cardAppear 0.5s ease-out;
  position: relative;
  overflow: hidden;
}

@keyframes cardAppear {
  from {
    opacity: 0;
    transform: translateY(20px) scale(0.97);
  }
  to {
    opacity: 1;
    transform: translateY(0) scale(1);
  }
}

/* Logo section */
.logo-container {
  display: flex;
  justify-content: center;
  margin-bottom: 20px;
}

.logo-icon {
  width: 72px;
  height: 72px;
  background: var(--primary-gradient);
  border-radius: 20px;
  display: flex;
  align-items: center;
  justify-content: center;
  box-shadow: var(--shadow-primary);
  animation: logoBreathe 4s ease-in-out infinite;
}

.logo-icon svg {
  width: 40px;
  height: 40px;
  color: #ffffff;
}

@keyframes logoBreathe {
  0%, 100% {
    transform: scale(1);
    box-shadow: var(--shadow-primary);
  }
  50% {
    transform: scale(1.04);
    box-shadow: 0 10px 28px rgba(102, 126, 234, 0.45);
  }
}

/* Typography */
.title {
  text-align: center;
  margin-bottom: 8px;
  font-size: 28px;
  font-weight: 700;
  color: var(--text-primary);
  letter-spacing: 0.5px;
}

.subtitle {
  text-align: center;
  color: var(--text-secondary);
  margin-bottom: 36px;
  font-size: 15px;
  letter-spacing: 2px;
}

.origin-warning {
  margin: -18px 0 20px;
  padding: 10px 14px;
  border-radius: 10px;
  color: var(--text-warning);
  background: var(--bg-notice-warning);
  border: 1px solid var(--border-notice-warning);
  font-size: 12px;
  line-height: 1.6;
}

/* Form styles */
.login-form {
  margin-top: 24px;
}

.login-form :deep(.el-form-item) {
  margin-bottom: 24px;
}

.login-form :deep(.el-input__wrapper) {
  background: var(--bg-input);
  border: 1px solid var(--border-color);
  border-radius: 12px;
  box-shadow: none;
  transition: background-color 0.2s ease, border-color 0.2s ease, box-shadow 0.2s ease;
  padding: 4px 16px;
}

.login-form :deep(.el-input__wrapper:hover) {
  background: var(--bg-input-hover);
  border-color: var(--border-strong);
}

.login-form :deep(.el-input__wrapper.is-focus) {
  background: var(--bg-input-focus);
  border-color: var(--primary-color);
  box-shadow: 0 0 0 3px rgba(102, 126, 234, 0.22);
}

.login-form :deep(.el-input__inner) {
  color: var(--text-primary);
  font-size: 15px;
}

.login-form :deep(.el-input__inner::placeholder) {
  color: var(--el-text-color-placeholder);
}

.login-form :deep(.el-input__prefix),
.login-form :deep(.el-input__suffix) {
  color: var(--text-muted);
}

/* Remember checkbox */
.remember-item {
  margin-bottom: 28px !important;
}

.remember-item :deep(.el-checkbox__label) {
  color: var(--text-secondary);
  font-size: 14px;
}

/* Login button */
.submit-item {
  margin-bottom: 20px !important;
}

.login-btn {
  width: 100%;
  height: 48px;
  font-size: 16px;
  font-weight: 600;
  letter-spacing: 4px;
  border: none;
  border-radius: 12px;
  background: var(--primary-gradient);
  box-shadow: var(--shadow-primary);
  transition: transform 0.2s ease, box-shadow 0.2s ease;
}

.login-btn:hover {
  transform: translateY(-2px);
  box-shadow: 0 10px 30px rgba(102, 126, 234, 0.45);
}

.login-btn:active {
  transform: translateY(0);
}

/* Footer text */
.footer-text {
  text-align: center;
  margin-top: 24px;
  color: var(--text-muted);
  font-size: 12px;
}

/* Form error styles */
.login-form :deep(.el-form-item__error) {
  color: var(--el-color-danger);
  font-size: 12px;
  padding-top: 4px;
}

@keyframes shake {
  0%, 100% { transform: translateX(0); }
  10%, 30%, 50%, 70%, 90% { transform: translateX(-8px); }
  20%, 40%, 60%, 80% { transform: translateX(8px); }
}

.shake {
  animation: shake 0.5s ease-in-out;
}

.login-form :deep(.el-form-item.is-error .el-input__wrapper) {
  border-color: var(--el-color-danger) !important;
}

@media (prefers-reduced-motion: reduce) {
  .circle,
  .login-card,
  .logo-icon,
  .shake {
    animation: none !important;
  }
}

/* Responsive design */
@media (max-width: 480px) {
  .login-card {
    width: 90%;
    padding: 36px 24px;
    margin: 20px;
  }

  .title {
    font-size: 24px;
  }

  .logo-icon {
    width: 60px;
    height: 60px;
  }

  .logo-icon svg {
    width: 32px;
    height: 32px;
  }
}
</style>
