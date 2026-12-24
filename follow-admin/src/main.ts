import { createApp } from 'vue'
import { createPinia } from 'pinia'
import App from './App.vue'
import router from './router'
import { useAuthStore } from './stores/auth'
import { setSessionExpiredHandler } from './api'
import { installElementPlus } from './plugins/elementPlus'
import { loadRememberedIdentifier } from './utils/rememberedAccount'
import { initTheme } from './utils/theme'
import './styles/tokens.css'
import './styles/theme.css'
import './styles/admin-components.css'

initTheme()

async function bootstrap(): Promise<void> {
  const app = createApp(App)
  const pinia = createPinia()

  app.use(pinia)
  installElementPlus(app)

  const authStore = useAuthStore(pinia)
  authStore.clearLegacyAuthStorage()
  try {
    loadRememberedIdentifier(localStorage)
  } catch {
    // Browser storage may be disabled in strict privacy contexts.
  }

  await authStore.restoreSession()
  app.use(router)
  await router.isReady()

  setSessionExpiredHandler(() => {
    authStore.expireSession()
    const currentRoute = router.currentRoute.value
    if (currentRoute.path !== '/login') {
      void router.replace({
        path: '/login',
        query: { redirect: currentRoute.fullPath, reason: 'expired' }
      })
    }
  })

  app.mount('#app')
}

void bootstrap()
