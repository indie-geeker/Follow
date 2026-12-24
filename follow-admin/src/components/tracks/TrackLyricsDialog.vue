<template>
  <el-dialog
    v-model="visible"
    :title="track ? `曲目歌词 — ${track.title}` : '曲目歌词'"
    width="min(640px, calc(100vw - 32px))"
    class="custom-dialog"
    @closed="emit('closed')"
  >
    <div v-loading="loading" class="lyrics-content">
      <div v-if="error" class="inline-notice inline-notice--danger" role="alert">
        <span>{{ error }}</span>
        <el-button v-if="canRetry" link type="danger" @click="emit('retry')">重试</el-button>
      </div>
      <div v-else-if="lyrics" class="lyrics-text">
        <pre>{{ lyrics }}</pre>
      </div>
      <div v-else-if="!loading && track?.lyricsInstrumental" class="no-lyrics">已标记为纯音乐（无歌词）</div>
      <div v-else-if="!loading" class="no-lyrics">暂无歌词内容</div>
    </div>
    <template v-if="track">
      <div class="lyrics-actions">
        <el-button :disabled="busy" @click="fileInput?.click()">上传歌词</el-button>
        <input ref="fileInput" type="file" accept=".lrc,.txt" hidden @change="upload" />
        <el-button :disabled="busy" @click="editing = !editing">{{ editing ? '收起编辑' : '编辑歌词' }}</el-button>
        <el-button v-if="capabilities.lrcLib" :loading="working" :disabled="loading" @click="search">搜索 LRCLIB</el-button>
        <el-button v-if="canClearLyrics" type="danger" text :disabled="busy" @click="remove">清除歌词</el-button>
      </div>
      <form v-if="capabilities.lrcLib" class="lrclib-search-form" @submit.prevent="search">
        <el-input
          v-model="searchTitle"
          size="small"
          clearable
          placeholder="自定义曲名关键词（默认使用当前曲名）"
          aria-label="LRCLIB 搜索曲名"
          :disabled="busy"
        />
        <el-input
          v-model="searchArtist"
          size="small"
          clearable
          placeholder="自定义艺术家（可选）"
          aria-label="LRCLIB 搜索艺术家"
          :disabled="busy"
        />
        <el-button native-type="submit" size="small" :loading="working" :disabled="loading">按关键词搜</el-button>
      </form>
      <div v-if="editing" class="lyrics-editor">
        <el-input v-model="draft" type="textarea" :rows="6" aria-label="编辑歌词" :disabled="busy" />
        <div class="lyrics-actions">
          <el-button type="primary" :disabled="!draft.trim() || loading" :loading="working" @click="saveDraft">保存歌词</el-button>
        </div>
      </div>
      <div v-if="searched" class="candidate-list">
        <p v-if="!candidates.length" class="candidate-empty">未找到候选歌词，可调整上方曲名或艺术家关键词重试。</p>
        <details v-for="candidate in candidates" :key="candidate.id" class="candidate-card">
          <summary class="candidate-summary">
            <span>
              <strong>{{ candidate.trackName }}</strong>
              · {{ candidate.artistName }}
              <template v-if="candidate.albumName"> · {{ candidate.albumName }}</template>
              · {{ Math.round(candidate.duration) }} 秒
            </span>
            <el-tag size="small" :type="candidate.syncedLyrics ? 'success' : 'info'">
              {{ candidate.instrumental ? '纯音乐' : candidate.syncedLyrics ? '同步歌词' : '纯文本' }}
            </el-tag>
          </summary>
          <pre v-if="candidate.syncedLyrics || candidate.plainLyrics" class="candidate-preview">{{ candidate.syncedLyrics || candidate.plainLyrics }}</pre>
          <div class="candidate-actions">
            <el-button size="small" type="primary" :loading="working" :disabled="loading" @click="apply(candidate.id)">采用歌词</el-button>
          </div>
        </details>
      </div>
      <p v-if="actionError" class="inline-notice inline-notice--danger" role="alert">{{ actionError }}</p>
    </template>
  </el-dialog>
</template>

<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import { ElMessageBox } from 'element-plus'
import api from '@/api'
import { useCapabilitiesStore } from '@/stores/capabilities'
import type { Track } from '@/types/music'
import { getApiErrorMessage } from '@/utils/apiError'
import { isConfirmDismissed } from '@/utils/confirm'

interface Candidate {
  id: number
  trackName: string
  artistName: string
  albumName?: string
  duration: number
  instrumental: boolean
  syncedLyrics?: string
  plainLyrics?: string
}
const capabilities = useCapabilitiesStore()
const visible = defineModel<boolean>('visible', { required: true })

const props = defineProps<{
  track?: Track | null
  loading: boolean
  lyrics: string
  error: string
  canRetry: boolean
}>()

const emit = defineEmits<{
  changed: []
  retry: []
  closed: []
}>()
const fileInput = ref<HTMLInputElement>()
const working = ref(false)
const editing = ref(false)
const draft = ref('')
const searchTitle = ref('')
const searchArtist = ref('')
const candidates = ref<Candidate[]>([])
const searched = ref(false)
const actionError = ref('')
let activeRequestToken = 0
const MAX_LYRICS_BYTES = 1024 * 1024
const busy = computed(() => props.loading || working.value)
const canClearLyrics = computed(() =>
  Boolean(props.track?.lyricsUrl || props.track?.lyricsInstrumental)
)
watch(() => props.track?.id, () => {
  activeRequestToken += 1
  working.value = false
  editing.value = false
  draft.value = ''
  searchTitle.value = props.track?.title ?? ''
  searchArtist.value = props.track?.artist?.name ?? ''
  candidates.value = []
  searched.value = false
  actionError.value = ''
})
watch(() => [editing.value, props.lyrics] as const, ([isEditing, lyrics]) => {
  if (isEditing) draft.value = lyrics
})

async function run(action: (id: string, token: number) => Promise<void>) {
  const id = props.track?.id
  if (!id || working.value || props.loading) return
  const token = ++activeRequestToken
  actionError.value = ''
  working.value = true
  try {
    await action(id, token)
  } catch (err) {
    if (token === activeRequestToken && !isConfirmDismissed(err)) {
      actionError.value = getApiErrorMessage(err, '歌词操作失败')
    }
  } finally {
    if (token === activeRequestToken) working.value = false
  }
}
function search() {
  return run(async (id, token) => {
    const q = searchTitle.value.trim() || undefined
    const artist = searchArtist.value.trim() || undefined
    const { data } = await api.get<Candidate[]>(`/api/admin/tracks/${id}/lyrics/search`, {
      params: { q, artist }
    })
    if (token === activeRequestToken && props.track?.id === id) {
      candidates.value = data
      searched.value = true
    }
  })
}
function apply(candidateId: number) {
  return run(async (id, token) => {
    const replace = Boolean(props.lyrics || props.track?.lyricsUrl)
    if (replace) await ElMessageBox.confirm('用选中的候选歌词替换当前歌词？', '替换歌词')
    if (token !== activeRequestToken) return
    await api.post(`/api/admin/tracks/${id}/lyrics/apply`, { candidateId, replace })
    if (token === activeRequestToken && props.track?.id === id) emit('changed')
  })
}
function remove() {
  return run(async (id, token) => {
    await ElMessageBox.confirm('清除已保存的歌词？直读曲目仍可显示同目录旁车歌词。', '清除歌词')
    if (token !== activeRequestToken) return
    await api.delete(`/api/admin/tracks/${id}/lyrics`)
    if (token === activeRequestToken && props.track?.id === id) emit('changed')
  })
}
function save(file: Blob, name: string) {
  if (file.size > MAX_LYRICS_BYTES) {
    actionError.value = '歌词文件不能超过 1 MB'
    return
  }
  return run(async (id, token) => {
    const data = new FormData()
    data.append('file', file, name)
    await api.post(`/api/tracks/${id}/lyrics`, data)
    if (token === activeRequestToken && props.track?.id === id) {
      editing.value = false
      emit('changed')
    }
  })
}
function upload(event: Event) {
  const input = event.target as HTMLInputElement
  const file = input.files?.[0]
  input.value = ''
  if (file) void save(file, file.name)
}
function saveDraft() {
  const fileName = /\[\d{1,2}:\d{2}/.test(draft.value) ? 'lyrics.lrc' : 'lyrics.txt'
  return save(new Blob([draft.value], { type: 'text/plain' }), fileName)
}
</script>

<style scoped>
.lyrics-actions { display: flex; flex-wrap: wrap; gap: 8px; margin-block: 12px; }
.lrclib-search-form {
  display: grid;
  grid-template-columns: minmax(0, 1fr) minmax(0, 1fr) auto;
  gap: 8px;
  margin-bottom: 12px;
}
.lyrics-editor {
  display: grid;
  gap: 8px;
}
.candidate-list {
  display: grid;
  gap: 8px;
  max-height: 260px;
  overflow-y: auto;
  margin-top: 8px;
}
.candidate-empty {
  margin: 4px 0;
  color: var(--text-muted);
  font-size: 13px;
}
.candidate-card {
  padding: 10px 12px;
  border-radius: 8px;
  border: 1px solid var(--border-color);
  background: var(--bg-surface);
}
.candidate-summary {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  cursor: pointer;
  font-size: 13px;
  color: var(--text-primary);
}
.candidate-preview {
  max-height: 180px;
  overflow: auto;
  white-space: pre-wrap;
  margin: 10px 0;
  padding: 10px;
  border-radius: 6px;
  background: var(--bg-lyrics);
  font-size: 12px;
}
.candidate-actions {
  display: flex;
  justify-content: flex-end;
}

.lyrics-content {
  max-height: 55vh;
  overflow-y: auto;
  padding: 16px;
  background: var(--bg-lyrics);
  border: 1px solid var(--border-subtle);
  border-radius: 8px;
}

.lyrics-text pre {
  white-space: pre-wrap;
  font-family: inherit;
  margin: 0;
  line-height: 1.7;
  color: var(--text-primary);
}

.no-lyrics {
  text-align: center;
  color: var(--text-muted);
  padding: 20px;
}

@media (max-width: 640px) {
  .lrclib-search-form {
    grid-template-columns: 1fr;
  }
}
</style>
