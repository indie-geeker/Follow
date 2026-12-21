<template>
  <div class="create-import-page">
    <div class="page-top-actions">
      <button class="back-link" type="button" @click="router.push({ name: 'MusicImports' })">
        <el-icon><ArrowLeft /></el-icon>
        返回任务列表
      </button>
      <el-button
        v-if="capabilities?.canUpload"
        type="primary"
        @click="router.push({ name: 'MusicImportFolderUpload' })"
      >
        上传电脑文件夹
      </el-button>
    </div>

    <div class="create-grid">
      <el-card class="form-panel">
        <div class="panel-heading">
          <span class="step-index">01</span>
          <div>
            <span class="eyebrow">SOURCE SELECTION</span>
            <h2>选择服务器目录</h2>
            <p>浏览服务器音乐库，选择要扫描的目录及其子目录。</p>
          </div>
        </div>

        <div v-if="capabilityMessage" class="capability-note" :class="capabilityNoteClass" role="status">
          <span class="capability-note__dot" aria-hidden="true"></span>
          <span>{{ capabilityMessage }}</span>
          <el-button link :loading="loadingCapabilities" :disabled="submitting" @click="loadCapabilities">
            重新检查
          </el-button>
        </div>

        <el-form label-position="top" @submit.prevent="createBatch">
          <el-form-item label="扫描目录">
            <div class="directory-browser" :aria-busy="directoryState.loading">
              <nav class="directory-breadcrumbs" aria-label="服务器目录路径">
                <template v-for="(crumb, index) in breadcrumbs" :key="crumb.relativePath">
                  <span v-if="index" aria-hidden="true">/</span>
                  <button
                    type="button"
                    :disabled="!sourceReady || directoryState.loading || submitting"
                    :aria-current="index === breadcrumbs.length - 1 ? 'location' : undefined"
                    @click="directoryBrowser.load(crumb.relativePath)"
                  >{{ crumb.name }}</button>
                </template>
              </nav>
              <div class="directory-toolbar">
                <el-button
                  :icon="ArrowLeft"
                  :disabled="!sourceReady || directoryState.loading || submitting || directoryState.result?.parentRelativeDirectory == null"
                  @click="directoryBrowser.load(directoryState.result!.parentRelativeDirectory!)"
                >上一级</el-button>
                <el-button
                  :icon="Refresh"
                  :disabled="!sourceReady || directoryState.loading || submitting"
                  @click="directoryBrowser.load(selectedDirectory, directoryState.result?.page ?? 1)"
                >刷新目录</el-button>
              </div>
              <div v-if="directoryState.error" class="directory-error" role="alert">
                <span>{{ directoryState.error }}</span>
                <el-button link type="primary" :disabled="directoryState.loading || submitting" @click="directoryBrowser.retry">
                  重试
                </el-button>
              </div>
              <div v-else-if="directoryState.loading" class="directory-empty" role="status">正在读取目录…</div>
              <div v-else-if="!sourceReady" class="directory-empty">服务器音乐目录就绪后，可在这里浏览和选择。</div>
              <ul v-else-if="directoryState.result?.directories.length" class="directory-list" aria-label="子目录">
                <li v-for="directory in directoryState.result.directories" :key="directory.relativePath">
                  <button
                    type="button"
                    :disabled="submitting"
                    :aria-label="`打开目录 ${directory.name}`"
                    @click="directoryBrowser.load(directory.relativePath)"
                  >
                    <el-icon><FolderOpened /></el-icon>
                    <span>{{ directory.name }}</span>
                    <el-icon><ArrowRight /></el-icon>
                  </button>
                </li>
              </ul>
              <div v-else class="directory-empty">当前目录没有子目录，可以直接扫描其中的音乐。</div>
              <AdminPagination
                v-if="directoryState.result && directoryState.result.totalCount > 0 && !directoryState.error"
                :current-page="directoryState.result.page"
                :page-size="directoryState.result.pageSize"
                :total="directoryState.result.totalCount"
                :disabled="directoryState.loading || submitting"
                @current-change="directoryBrowser.load(selectedDirectory, $event, directoryState.result!.pageSize)"
                @size-change="directoryBrowser.load(selectedDirectory, 1, $event)"
              />
              <div v-if="directoryState.result && sourceReady" class="directory-selection" role="status">
                <span>已选目录</span>
                <strong>{{ selectedDirectory || '音乐根目录（整个音乐库）' }}</strong>
              </div>
            </div>
            <p class="field-hint">选择音乐根目录表示整个服务器挂载目录；扫描会包含所选目录及其所有子目录。</p>
          </el-form-item>

          <el-form-item>
            <el-checkbox
              v-model="form.autoStart"
              :disabled="!canSubmit"
            >
              扫描完成后自动开始相似分析
            </el-checkbox>
          </el-form-item>

          <div class="form-actions">
            <el-button :disabled="submitting" @click="router.push({ name: 'MusicImports' })">
              取消
            </el-button>
            <el-button
              type="primary"
              :loading="submitting"
              :disabled="!canSubmit"
              @click="createBatch"
            >
              创建并扫描
            </el-button>
          </div>
        </el-form>
      </el-card>

      <aside class="safety-panel">
        <span class="eyebrow">SAFETY CONTRACT</span>
        <h3>从服务器音乐库扫描</h3>
        <ol class="safety-steps">
          <li>
            <span>1</span>
            <div>
              <strong>服务器挂载</strong>
              <p>先配置一个只读音乐根目录，再在左侧选择其中的目录。</p>
            </div>
          </li>
          <li>
            <span>2</span>
            <div>
              <strong>只读扫描</strong>
              <p>服务端递归读取目录，不重命名、移动或删除任何源文件。</p>
            </div>
          </li>
          <li>
            <span>3</span>
            <div>
              <strong>可恢复任务</strong>
              <p>每个文件单独记录结果，可暂停、恢复并重试失败项。</p>
            </div>
          </li>
        </ol>
        <div class="format-note">
          <span>支持格式</span>
          <strong>{{ supportedFormats }}</strong>
        </div>
      </aside>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { ElMessage } from 'element-plus'
import { ArrowLeft, ArrowRight, FolderOpened, Refresh } from '@element-plus/icons-vue'
import AdminPagination from '@/components/AdminPagination.vue'
import musicImports from '@/api/musicImports'
import type { MusicImportCapabilities } from '@/types/musicImport'
import { getApiErrorMessage } from '@/utils/apiError'
import { createMusicImportDirectoryBrowser } from '@/utils/musicImportDirectoryBrowser'
import { createRequestId } from '@/utils/requestId'

const router = useRouter()
const capabilities = ref<MusicImportCapabilities | null>(null)
const loadingCapabilities = ref(true)
const capabilitiesError = ref('')
const submitting = ref(false)
let clientRequestId = createRequestId()
let submissionFailed = false
const form = reactive({
  autoStart: false
})
const directoryBrowser = createMusicImportDirectoryBrowser(musicImports.listDirectories)
const directoryState = directoryBrowser.state
const selectedDirectory = computed(() => directoryState.result?.relativeDirectory ?? '')

watch([selectedDirectory, () => form.autoStart], () => {
  if (!submissionFailed) return
  clientRequestId = createRequestId()
  submissionFailed = false
})
const breadcrumbs = computed(() => {
  const result = [{ name: '音乐根目录', relativePath: '' }]
  let relativePath = ''
  for (const name of selectedDirectory.value.split('/').filter(Boolean)) {
    relativePath = relativePath ? `${relativePath}/${name}` : name
    result.push({ name, relativePath })
  }
  return result
})

const sourceReady = computed(() => Boolean(
  capabilities.value?.enabled && capabilities.value.sourceAvailable
))

const canSubmit = computed(() => (
  sourceReady.value &&
  capabilities.value?.canIngest &&
  !loadingCapabilities.value &&
  directoryState.result !== null &&
  !directoryState.loading &&
  !directoryState.error &&
  !submitting.value
))

const capabilityMessage = computed(() => {
  if (loadingCapabilities.value) return '正在检查服务器挂载状态…'
  if (capabilitiesError.value) return capabilitiesError.value
  if (!capabilities.value?.enabled) return '请先在服务器配置并启用只读音乐根目录，再点击“重新检查”。'
  if (!capabilities.value.sourceAvailable) return '服务器音乐根目录不可用，请检查挂载后重新检查。'
  if (!capabilities.value.canIngest) return '音频分析服务未就绪，可以浏览目录，暂时无法创建扫描任务。'
  return capabilities.value.sourceAlias
    ? `服务器只读源已就绪：${capabilities.value.sourceAlias}`
    : '服务器只读源目录已就绪。'
})

const capabilityNoteClass = computed(() => ({
  'capability-note--ready': sourceReady.value && capabilities.value?.canIngest && !capabilitiesError.value,
  'capability-note--warning': loadingCapabilities.value || (sourceReady.value && !capabilities.value?.canIngest)
}))

const supportedFormats = 'MP3 · FLAC · WAV · AAC · OGG · M4A · OPUS · AIFF'
let capabilityRequest = 0

async function loadCapabilities() {
  const request = ++capabilityRequest
  loadingCapabilities.value = true
  capabilitiesError.value = ''
  directoryBrowser.dispose()
  try {
    const result = await musicImports.getCapabilities()
    if (request !== capabilityRequest) return
    capabilities.value = result
    if (sourceReady.value) {
      await directoryBrowser.load(selectedDirectory.value)
    } else {
      directoryState.result = null
      directoryState.loading = false
      directoryState.error = ''
    }
  } catch (error) {
    if (request !== capabilityRequest) return
    capabilities.value = null
    capabilitiesError.value = getApiErrorMessage(error, '无法读取服务器导入配置，请重新检查。')
  } finally {
    if (request === capabilityRequest) loadingCapabilities.value = false
  }
}

async function createBatch() {
  if (!canSubmit.value) return

  submitting.value = true
  try {
    const batch = await musicImports.createBatch({
      clientRequestId,
      relativeDirectory: selectedDirectory.value,
      autoStart: form.autoStart
    })
    submissionFailed = false
    ElMessage.success('导入任务已创建，服务器正在扫描目录')
    await router.push({ name: 'MusicImportDetail', params: { jobId: batch.id } })
  } catch (error) {
    submissionFailed = true
    ElMessage.error(getApiErrorMessage(error, '任务创建失败，请检查目录后重试'))
  } finally {
    submitting.value = false
  }
}

onMounted(() => {
  void loadCapabilities()
})
onBeforeUnmount(() => {
  capabilityRequest += 1
  directoryBrowser.dispose()
})
</script>

<style scoped>
.create-import-page {
  display: grid;
  gap: 18px;
  max-width: 1120px;
  margin: 0 auto;
}

.page-top-actions {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 12px;
}

.create-grid {
  display: grid;
  grid-template-columns: minmax(0, 1.55fr) minmax(280px, 0.85fr);
  gap: 20px;
  align-items: start;
}

.form-panel {
  background: var(--bg-panel);
  border: 1px solid var(--border-color);
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-card);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
}

.form-panel :deep(.el-card__body) {
  padding: 28px;
}

.panel-heading {
  display: grid;
  grid-template-columns: auto 1fr;
  gap: 16px;
  margin-bottom: 24px;
}

.step-index {
  display: grid;
  place-items: center;
  width: 44px;
  height: 44px;
  color: var(--text-accent);
  font: 700 13px/1 'SF Mono', ui-monospace, monospace;
  background: var(--bg-accent-subtle);
  border: 1px solid var(--border-accent);
  border-radius: 10px;
}

.panel-heading h2,
.safety-panel h3 {
  margin: 5px 0 7px;
  color: var(--text-primary);
}

.panel-heading p,
.safety-panel p {
  margin: 0;
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.6;
}

.capability-note {
  display: flex;
  align-items: center;
  gap: 10px;
  margin-bottom: 22px;
  padding: 12px 14px;
  color: var(--text-danger);
  background: var(--bg-notice-danger);
  border: 1px solid var(--border-notice-danger);
  border-radius: 10px;
  font-size: 13px;
}

.capability-note--warning {
  color: var(--text-warning);
  background: var(--bg-notice-warning);
  border-color: var(--border-notice-warning);
}

.capability-note--ready {
  color: var(--text-success);
  background: var(--bg-notice-success);
  border-color: var(--border-notice-success);
}

.capability-note__dot {
  flex: 0 0 auto;
  width: 8px;
  height: 8px;
  background: currentColor;
  border-radius: 50%;
}

.capability-note > span:nth-child(2) { flex: 1; }
.capability-note .el-button { flex-shrink: 0; color: inherit; }

.directory-browser {
  width: 100%;
  overflow: hidden;
  background: var(--bg-panel-subtle);
  border: 1px solid var(--border-color);
  border-radius: 12px;
}

.directory-breadcrumbs {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 5px;
  padding: 12px;
  color: var(--text-muted);
}

.directory-breadcrumbs button {
  padding: 5px 7px;
  max-width: 100%;
  overflow-wrap: anywhere;
  color: var(--text-accent);
  background: none;
  border: 0;
  border-radius: 5px;
  font: inherit;
  cursor: pointer;
}

.directory-breadcrumbs button[aria-current] { color: var(--text-primary); font-weight: 600; }
.directory-breadcrumbs button:disabled { cursor: default; }
.directory-breadcrumbs button:focus-visible,
.directory-list button:focus-visible { outline: 2px solid var(--focus-ring); outline-offset: -2px; }

.directory-toolbar { display: flex; gap: 8px; padding: 0 12px 12px; }
.directory-toolbar .el-button + .el-button { margin-left: 0; }
.directory-list { max-height: min(320px, 45dvh); overflow-y: auto; margin: 0; padding: 0; list-style: none; }
.directory-list li { border-top: 1px solid var(--border-subtle); }
.directory-list button {
  display: grid;
  grid-template-columns: 20px minmax(0, 1fr) 16px;
  align-items: center;
  gap: 10px;
  width: 100%;
  min-height: 46px;
  padding: 10px 16px;
  color: var(--text-primary);
  background: none;
  border: 0;
  font: inherit;
  text-align: left;
  cursor: pointer;
}
.directory-list button:hover { background: var(--bg-accent-subtle); }
.directory-list button:disabled { opacity: 0.5; cursor: default; }
.directory-list button span { overflow-wrap: anywhere; }
.directory-list .el-icon { color: var(--text-eyebrow); }
.directory-empty { padding: 24px 16px; color: var(--text-secondary); line-height: 1.6; }
.directory-error { display: flex; align-items: center; gap: 12px; padding: 16px; color: var(--text-danger); }
.directory-error > span { flex: 1; overflow-wrap: anywhere; }
.directory-selection {
  display: grid;
  gap: 4px;
  padding: 12px 16px;
  background: var(--bg-accent-subtle);
  border-top: 1px solid var(--border-accent);
  line-height: 1.5;
}
.directory-selection span { color: var(--text-eyebrow); font-size: 12px; }
.directory-selection strong { color: var(--text-primary); font-size: 13px; overflow-wrap: anywhere; }

.form-panel :deep(.el-form-item__label) {
  color: var(--text-primary);
  font-weight: 600;
}

.field-hint {
  margin: 8px 0 0;
  color: var(--text-muted);
  font-size: 12px;
  line-height: 1.5;
}

.form-actions {
  display: flex;
  justify-content: flex-end;
  gap: 10px;
  padding-top: 8px;
}

.safety-panel {
  padding: 24px;
  color: var(--text-primary);
  background: var(--bg-hero);
  border: 1px solid var(--border-accent);
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-card);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
}

.safety-steps {
  display: grid;
  gap: 18px;
  margin: 24px 0;
  padding: 0;
  list-style: none;
}

.safety-steps li {
  display: grid;
  grid-template-columns: 28px 1fr;
  gap: 12px;
}

.safety-steps li > span {
  display: grid;
  place-items: center;
  width: 28px;
  height: 28px;
  color: var(--text-accent);
  font: 700 11px/1 'SF Mono', ui-monospace, monospace;
  background: var(--bg-accent-subtle);
  border-radius: 8px;
}

.safety-steps strong {
  display: block;
  margin: 2px 0 4px;
  font-size: 14px;
  color: var(--text-primary);
}

.format-note {
  display: grid;
  gap: 6px;
  padding-top: 18px;
  border-top: 1px solid var(--border-subtle);
}

.format-note span {
  color: var(--text-muted);
  font-size: 11px;
}

.format-note strong {
  color: var(--text-eyebrow);
  font: 700 12px/1.5 'SF Mono', ui-monospace, monospace;
}

@media (max-width: 900px) {
  .create-grid {
    grid-template-columns: 1fr;
  }
}

@media (max-width: 520px) {
  .form-panel :deep(.el-card__body),
  .safety-panel {
    padding: 20px;
  }

  .form-actions {
    align-items: stretch;
    flex-direction: column-reverse;
  }

  .form-actions .el-button {
    width: 100%;
    margin: 0;
  }
}
</style>
