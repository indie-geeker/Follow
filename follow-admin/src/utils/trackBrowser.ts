import { reactive } from 'vue'
import { getApiErrorMessage } from './apiError.ts'
import type { Track } from '../types/music.ts'

export type TrackSummary = Track
export interface TrackQuery {
  page: number
  pageSize: number
  search?: string
  artistId?: string
  albumId?: string
  includeMissing?: boolean
  onlyMissing?: boolean
}

export function createTrackBrowser(
  fetchPage: (params: TrackQuery) => Promise<{ tracks: TrackSummary[]; totalCount: number }>
) {
  const filters = reactive({
    search: '',
    artistId: '',
    albumId: '',
    includeMissing: false,
    onlyMissing: false
  })
  const state = reactive({
    tracks: [] as TrackSummary[],
    total: 0,
    page: 1,
    pageSize: 20,
    loading: false,
    error: ''
  })
  let latestRequest = 0
  let appliedFilters: Pick<
    TrackQuery,
    'search' | 'artistId' | 'albumId' | 'includeMissing' | 'onlyMissing'
  > = {}

  async function load(page = state.page) {
    const request = ++latestRequest
    state.page = page
    state.loading = true
    state.error = ''
    try {
      const response = await fetchPage({ page, pageSize: state.pageSize, ...appliedFilters })
      if (request !== latestRequest) return
      state.tracks = response.tracks
      state.total = response.totalCount
    } catch (error: unknown) {
      if (request === latestRequest) {
        state.error = getApiErrorMessage(error, '曲目加载失败，请检查网络后重试。')
      }
    } finally {
      if (request === latestRequest) state.loading = false
    }
  }
  function search() {
    appliedFilters = {
      search: filters.search.trim() || undefined,
      artistId: filters.artistId || undefined,
      albumId: filters.albumId || undefined,
      ...(filters.onlyMissing
        ? { onlyMissing: true }
        : filters.includeMissing
          ? { includeMissing: true }
          : {})
    }
    return load(1)
  }
  function reset() {
    Object.assign(filters, {
      search: '',
      artistId: '',
      albumId: '',
      includeMissing: false,
      onlyMissing: false
    })
    return search()
  }
  return {
    state,
    filters,
    load,
    search,
    reset,
    dispose: () => {
      latestRequest++
    }
  }
}
