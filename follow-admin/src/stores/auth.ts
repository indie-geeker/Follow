import { computed, ref } from 'vue'
import { isAxiosError } from 'axios'
import { defineStore } from 'pinia'
import api, { resetSessionExpiredNotification } from '@/api'
import { isSessionRejection } from '@/api/httpClient'
import { useCapabilitiesStore } from '@/stores/capabilities'
import { getApiErrorMessage } from '@/utils/apiError'

interface User {
  id: string
  username: string
  email: string
  role: string
  avatarUrl?: string
}

interface AuthPayload {
  user: User
}

interface ApiEnvelope<T> {
  code: number
  message?: string
  data: T
}

type AuthStatus = 'unknown' | 'authenticated' | 'anonymous'

function readAuthPayload(response: { data: ApiEnvelope<AuthPayload> }): AuthPayload {
  if (response.data.code !== 0 || !response.data.data?.user) {
    throw new Error(response.data.message || '认证失败')
  }
  return response.data.data
}

function readUser(response: { data: ApiEnvelope<User> }): User {
  if (response.data.code !== 0 || !response.data.data) {
    throw new Error(response.data.message || '会话恢复失败')
  }
  return response.data.data
}

export const useAuthStore = defineStore('auth', () => {
  const status = ref<AuthStatus>('unknown')
  const user = ref<User | null>(null)
  /** Set while the server could not say whether the session is still valid. */
  const restoreError = ref('')
  let restorePromise: Promise<boolean> | null = null

  const isRestored = computed(() => status.value !== 'unknown')
  const isAuthenticated = computed(
    () => status.value === 'authenticated' && user.value?.role === 'Admin'
  )
  const isAdmin = computed(() => user.value?.role === 'Admin')

  function clearLegacyAuthStorage(): void {
    try {
      localStorage.removeItem('token')
      localStorage.removeItem('refreshToken')
    } catch {
      // Ignore storage failures when browser storage is unavailable.
    }
  }

  function clearSession(): void {
    user.value = null
    status.value = 'anonymous'
    restoreError.value = ''
    useCapabilitiesStore().reset()
  }

  async function revokeNonAdminSession(): Promise<void> {
    try {
      await api.post('/api/auth/logout')
    } catch {
      // Server-side role policy still prevents this cookie session from using the admin API.
    } finally {
      clearSession()
    }
  }

  function resolveAdminDeviceName(): string {
    if (typeof navigator === 'undefined') return 'Follow Admin Web'
    const ua = navigator.userAgent || ''
    const browser = ua.includes('Edg/')
      ? 'Edge'
      : ua.includes('Chrome/')
        ? 'Chrome'
        : ua.includes('Firefox/')
          ? 'Firefox'
          : ua.includes('Safari/')
            ? 'Safari'
            : 'Browser'
    const os = ua.includes('Mac OS X')
      ? 'macOS'
      : ua.includes('Windows')
        ? 'Windows'
        : ua.includes('Linux')
          ? 'Linux'
          : ''
    return os ? `Follow Admin (${browser} · ${os})` : `Follow Admin (${browser})`
  }

  async function login(identifier: string, password: string): Promise<void> {
    const response = await api.post<ApiEnvelope<AuthPayload>>('/api/auth/login', {
      identifier,
      password,
      tokenTransport: 'cookie',
      deviceName: resolveAdminDeviceName()
    })
    const payload = readAuthPayload(response)

    if (payload.user.role !== 'Admin') {
      await revokeNonAdminSession()
      throw new Error('仅管理员可访问')
    }

    user.value = payload.user
    status.value = 'authenticated'
    restoreError.value = ''
    resetSessionExpiredNotification()
  }

  async function restoreSession(): Promise<boolean> {
    if (isRestored.value) return isAuthenticated.value
    if (restorePromise) return restorePromise

    restorePromise = (async () => {
      try {
        const response = await api.get<ApiEnvelope<User>>('/api/auth/me')
        const restoredUser = readUser(response)

        if (restoredUser.role !== 'Admin') {
          await revokeNonAdminSession()
          return false
        }

        user.value = restoredUser
        status.value = 'authenticated'
        restoreError.value = ''
        return true
      } catch (error) {
        if (isSessionRejection(error)) {
          clearSession()
        } else {
          // The cookie may still be good, so asking for the password would be wrong.
          restoreError.value = getApiErrorMessage(error, '无法连接服务器，请检查网络后重试。')
        }
        return false
      }
    })().finally(() => {
      restorePromise = null
    })

    return restorePromise
  }

  function rethrowUnlessUnauthorized(error: unknown): void {
    if (!isAxiosError(error) || error.response?.status !== 401) {
      throw error
    }
  }

  async function logout(): Promise<void> {
    await api.post('/api/auth/logout').catch(rethrowUnlessUnauthorized)
    clearSession()
    resetSessionExpiredNotification()
  }

  function expireSession(): void {
    clearSession()
  }

  return {
    status,
    user,
    restoreError,
    isRestored,
    isAuthenticated,
    isAdmin,
    clearLegacyAuthStorage,
    login,
    restoreSession,
    logout,
    expireSession
  }
})
