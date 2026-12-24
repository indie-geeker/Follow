<template>
  <Transition name="slide-up">
    <div v-if="track" class="audio-player">
      <div class="player-info">
        <el-image
          v-if="toCoverProxyUrl(track.coverUrl)"
          :src="toCoverProxyUrl(track.coverUrl)"
          fit="cover"
          class="player-cover"
        />
        <div v-else class="player-cover-placeholder">
          <el-icon><Headset /></el-icon>
        </div>
        <div class="player-text">
          <div class="player-title">{{ track.title }}</div>
          <div class="player-artist">{{ track.artist?.name || '未知艺术家' }}</div>
        </div>
      </div>
      <audio
        ref="audioElement"
        :src="streamUrl || undefined"
        controls
        class="player-audio"
        :aria-label="`正在播放：${track.title}`"
        @ended="emit('ended')"
        @error="emit('error')"
      />
      <el-radio-group
        v-if="transcodingAvailable"
        :model-value="quality"
        size="small"
        class="player-quality"
        aria-label="试听音质"
        @change="emit('quality-change', $event as 'original' | 'medium')"
      >
        <el-radio-button value="original">原始</el-radio-button>
        <el-radio-button value="medium">192k</el-radio-button>
      </el-radio-group>
      <el-button
        :icon="Close"
        circle
        size="small"
        aria-label="关闭播放器"
        class="player-close"
        @click="emit('close')"
      />
    </div>
  </Transition>
</template>

<script setup lang="ts">
import { ref } from 'vue'
import { Close, Headset } from '@element-plus/icons-vue'
import type { Track } from '@/types/music'
import { toCoverProxyUrl } from '@/utils/coverUrl'

withDefaults(
  defineProps<{
    track: Track | null
    streamUrl: string
    transcodingAvailable?: boolean
    quality?: 'original' | 'medium'
  }>(),
  {
    transcodingAvailable: false,
    quality: 'original'
  }
)

const emit = defineEmits<{
  ended: []
  error: []
  close: []
  'quality-change': [quality: 'original' | 'medium']
}>()

const audioElement = ref<HTMLAudioElement | null>(null)

async function play(): Promise<void> {
  await audioElement.value?.play()
}

function reload(): void {
  audioElement.value?.load()
}

async function reloadWithUrl(url: string): Promise<void> {
  const audio = audioElement.value
  if (!audio) return
  audio.pause()
  audio.removeAttribute('src')
  audio.load()
  if (!url) return
  audio.src = url
  audio.load()
  try {
    await audio.play()
  } catch {
    // Browser autoplay policies may require pressing play on the native control.
  }
}

function stopAndClear(): void {
  const audio = audioElement.value
  audio?.pause()
  audio?.removeAttribute('src')
  audio?.load()
}

defineExpose({
  play,
  reload,
  reloadWithUrl,
  stopAndClear
})
</script>

<style scoped>
.audio-player {
  position: fixed;
  bottom: 0;
  left: var(--sidebar-width, 240px);
  right: 0;
  height: 80px;
  background: var(--bg-player);
  border-top: 1px solid var(--border-color);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
  display: flex;
  align-items: center;
  padding: 0 24px;
  gap: 16px;
  box-shadow: var(--shadow-lg);
  z-index: 1000;
}

.slide-up-enter-active,
.slide-up-leave-active {
  transition: transform 0.25s ease, opacity 0.25s ease;
}

.slide-up-enter-from,
.slide-up-leave-to {
  transform: translateY(100%);
  opacity: 0;
}

.player-info {
  display: flex;
  align-items: center;
  gap: 12px;
  min-width: 200px;
}

.player-cover {
  width: 56px;
  height: 56px;
  border-radius: 8px;
  flex-shrink: 0;
}

.player-cover-placeholder {
  width: 56px;
  height: 56px;
  border-radius: 8px;
  background: var(--bg-placeholder);
  border: 1px solid var(--border-subtle);
  display: flex;
  align-items: center;
  justify-content: center;
  color: var(--text-muted);
  font-size: 24px;
  flex-shrink: 0;
}

.player-text {
  color: var(--text-primary);
  min-width: 0;
}

.player-title {
  font-weight: 600;
  font-size: 14px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.player-artist {
  font-size: 12px;
  color: var(--text-secondary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.player-audio {
  flex: 1;
  height: 40px;
}

.player-quality {
  flex-shrink: 0;
}

.player-close {
  color: var(--text-primary);
  background: var(--bg-surface);
  border: 1px solid var(--border-color);
}

.player-close:hover {
  background: var(--bg-surface-hover);
}

@media (max-width: 1023px) and (min-width: 768px) {
  .player-info {
    min-width: 0;
  }
}

@media (max-width: 767px) {
  .audio-player {
    height: auto;
    padding: 12px 16px calc(12px + env(safe-area-inset-bottom));
    display: grid;
    grid-template-columns: minmax(0, 1fr) 44px;
    gap: 10px;
  }

  .player-info {
    min-width: 0;
  }

  .player-audio {
    grid-column: 1 / -1;
    grid-row: 2;
    width: 100%;
    min-width: 0;
    height: 40px;
  }

  .player-quality {
    grid-column: 1 / -1;
    grid-row: 3;
    justify-self: start;
  }

  .player-close {
    grid-column: 2;
    grid-row: 1;
    min-width: 44px;
    min-height: 44px;
  }
}
</style>
