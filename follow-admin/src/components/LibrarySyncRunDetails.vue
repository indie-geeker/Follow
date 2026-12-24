<template>
  <div class="run-details">
    <section v-if="run.pendingMissingTracks">
      <p>熔断保护了 {{ run.pendingMissingTracks }} 首曲目，它们尚未标记为缺失：</p>
      <ul>
        <li v-for="path in run.pendingMissingPaths" :key="path"><code>{{ path }}</code></li>
      </ul>
      <p v-if="run.pendingMissingTracks > (run.pendingMissingPaths?.length ?? 0)">
        仅显示前 {{ run.pendingMissingPaths?.length ?? 0 }} 首。
      </p>
    </section>
    <section v-if="run.fileFailures?.length">
      <p>读取失败，显示 {{ run.fileFailures.length }} / {{ run.failedFiles }} 项：</p>
      <ul>
        <li v-for="file in run.fileFailures" :key="file.relativePath">
          <code>{{ file.relativePath }}</code> · {{ file.reason }}
        </li>
      </ul>
    </section>
    <section v-if="run.ignoredGroups?.length">
      <p>忽略的文件：</p>
      <ul>
        <li v-for="group in run.ignoredGroups" :key="group.reason">
          <span :class="{ 'needs-attention': group.needsAttention }">{{ group.reason }} · {{ group.count }} 项</span>
          <details v-if="group.needsAttention">
            <summary>查看路径</summary>
            <ul>
              <li v-for="path in group.samples" :key="path"><code>{{ path }}</code></li>
              <li v-if="group.count > group.samples.length">另有 {{ group.count - group.samples.length }} 项未显示</li>
            </ul>
          </details>
        </li>
      </ul>
    </section>
    <p v-if="!run.pendingMissingTracks && !run.fileFailures?.length && !run.ignoredGroups?.length">
      没有失败或忽略的文件。
    </p>
  </div>
</template>

<script setup lang="ts">
import type { IgnoredGroup } from '@/utils/librarySync'

defineProps<{
  run: {
    failedFiles: number
    fileFailures?: { relativePath: string; reason: string }[] | null
    ignoredGroups?: IgnoredGroup[] | null
    pendingMissingTracks?: number
    pendingMissingPaths?: string[] | null
  }
}>()
</script>

<style scoped>
.run-details {
  display: grid;
  gap: 12px;
  color: var(--text-secondary);
  font-size: 13px;
}

.run-details p {
  margin: 0;
}

.run-details ul {
  margin: 6px 0 0;
  padding-left: 18px;
  display: grid;
  gap: 4px;
}

.run-details code {
  overflow-wrap: anywhere;
}

.run-details summary {
  cursor: pointer;
}

.needs-attention {
  color: var(--el-color-warning);
}
</style>
