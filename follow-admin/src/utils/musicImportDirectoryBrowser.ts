import { reactive } from 'vue'
import type { MusicImportDirectoryPage, MusicImportDirectoryParams } from '@/types/musicImport'
import { getApiErrorMessage } from './apiError.ts'

export function createMusicImportDirectoryBrowser(
  fetchPage: (params: MusicImportDirectoryParams) => Promise<MusicImportDirectoryPage>
) {
  const state = reactive({
    result: null as MusicImportDirectoryPage | null,
    loading: false,
    error: ''
  })
  let latestRequest = 0
  let requestedDirectory = ''
  let requestedPage = 1
  let requestedPageSize = 20

  async function load(
    relativeDirectory = state.result?.relativeDirectory ?? '',
    page = 1,
    pageSize = requestedPageSize
  ) {
    const request = ++latestRequest
    requestedDirectory = relativeDirectory
    requestedPage = page
    requestedPageSize = pageSize
    state.loading = true
    state.error = ''
    try {
      const result = await fetchPage({ relativeDirectory, page, pageSize })
      if (request === latestRequest) state.result = result
    } catch (error) {
      if (request !== latestRequest) return
      state.error = getApiErrorMessage(error, '目录加载失败，请检查服务器连接后重试。')
    } finally {
      if (request === latestRequest) state.loading = false
    }
  }

  return {
    state,
    load,
    retry: () => load(requestedDirectory, requestedPage, requestedPageSize),
    dispose: () => { latestRequest += 1 }
  }
}
