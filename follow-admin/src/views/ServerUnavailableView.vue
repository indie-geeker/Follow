<template>
  <section class="unavailable-page" aria-labelledby="unavailable-heading">
    <div class="unavailable-card">
      <h1 id="unavailable-heading">无法连接服务器</h1>
      <p role="alert">{{ authStore.restoreError || '暂时无法确认登录状态。' }}</p>
      <div class="unavailable-actions">
        <el-button type="primary" :loading="retrying" @click="retry">重试</el-button>
        <el-button :disabled="retrying" @click="router.push({ path: '/login', query: route.query })">重新登录</el-button>
      </div>
    </div>
  </section>
</template>

<script setup lang="ts">
import { ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useAuthStore } from '@/stores/auth'
import { safeRedirect } from '@/utils/redirect'

const router = useRouter()
const route = useRoute()
const authStore = useAuthStore()
const retrying = ref(false)

async function retry() {
  if (retrying.value) return
  const target = safeRedirect(route.query.redirect)
  retrying.value = true
  try {
    await authStore.restoreSession()
    // The router guard sends a rejected session to the login page.
    if (authStore.isRestored) await router.replace(target)
  } finally {
    retrying.value = false
  }
}
</script>

<style scoped>
.unavailable-page {
  display: grid;
  place-items: center;
  min-height: 100vh;
  padding: 24px;
}

.unavailable-card {
  width: min(460px, 100%);
  padding: 36px 32px;
  text-align: center;
  background: var(--bg-card);
  border: 1px solid var(--border-color);
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-card);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
}

.unavailable-card h1 {
  margin: 10px 0 12px;
  font-size: 28px;
  color: var(--text-primary);
}

.unavailable-card p {
  margin: 0 0 24px;
  color: var(--text-secondary);
  font-size: 14px;
  line-height: 1.7;
}

.unavailable-actions {
  display: flex;
  justify-content: center;
  flex-wrap: wrap;
  gap: 10px;
}

.unavailable-actions .el-button {
  margin: 0;
}
</style>
