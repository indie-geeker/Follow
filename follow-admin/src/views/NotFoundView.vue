<template>
  <section class="not-found-page" aria-labelledby="not-found-heading">
    <div class="not-found-card">
      <span class="eyebrow">404 NOT FOUND</span>
      <h1 id="not-found-heading">页面未找到</h1>
      <p>你访问的后台页面不存在或已被移动，可以返回仪表盘继续管理音乐库。</p>
      <div class="not-found-actions">
        <el-button type="primary" @click="router.push('/')">返回仪表盘</el-button>
        <el-button @click="router.back()">返回上一页</el-button>
      </div>
    </div>
  </section>
</template>

<script setup lang="ts">
import { useRouter } from 'vue-router'

const router = useRouter()
</script>

<style scoped>
.not-found-page {
  display: grid;
  place-items: center;
  min-height: calc(100% - 24px);
  padding: 24px;
}

.not-found-card {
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

.not-found-card h1 {
  margin: 10px 0 12px;
  font-size: 28px;
  color: var(--text-primary);
}

.not-found-card p {
  margin: 0 0 24px;
  color: var(--text-secondary);
  font-size: 14px;
  line-height: 1.7;
}

.not-found-actions {
  display: flex;
  justify-content: center;
  flex-wrap: wrap;
  gap: 10px;
}

.not-found-actions .el-button {
  margin: 0;
}
</style>
