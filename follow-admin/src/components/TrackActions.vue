<template>
  <div class="track-actions">
    <el-button
      text
      :aria-label="`播放：${track.title}`"
      :title="`播放：${track.title}`"
      :disabled="Boolean(track.missingSince)"
      @click="emit('play')"
    >
      <el-icon><VideoPlay /></el-icon>
    </el-button>
    <el-button text @click="emit('edit')">编辑</el-button>
    <el-dropdown trigger="click" @command="handleCommand">
      <el-button text :aria-label="`更多操作：${track.title}`" title="更多操作">
        <el-icon><MoreFilled /></el-icon>
      </el-button>
      <template #dropdown>
        <el-dropdown-menu>
          <el-dropdown-item command="lyrics">管理歌词</el-dropdown-item>
          <el-dropdown-item v-if="!track.externalLyrics || track.missingSince" command="delete" divided>
            <span class="danger-action">删除曲目</span>
          </el-dropdown-item>
        </el-dropdown-menu>
      </template>
    </el-dropdown>
  </div>
</template>
<script setup lang="ts">
import { VideoPlay, MoreFilled } from '@element-plus/icons-vue'
import type { TrackSummary } from '@/utils/trackBrowser'
defineProps<{ track: TrackSummary }>()
const emit = defineEmits<{ play: []; edit: []; lyrics: []; delete: [] }>()
function handleCommand(command: string) {
  if (command === 'lyrics') emit('lyrics')
  if (command === 'delete') emit('delete')
}
</script>
<style scoped>
.track-actions {
  display: flex;
  align-items: center;
  gap: 2px;
}
.track-actions .el-button {
  margin: 0;
  min-width: 44px;
  min-height: 44px;
  padding: 8px;
  color: var(--text-accent);
}
.track-actions .el-button:hover {
  color: var(--text-primary);
}
.track-actions .el-icon {
  font-size: 20px;
}
.danger-action {
  color: var(--el-color-danger);
}
</style>
