import { defineStore } from 'pinia'
import api from '@/api'
import { getApiErrorMessage } from '@/utils/apiError'

let inFlightLoad: Promise<void> | null = null
let loadGeneration = 0

export const useCapabilitiesStore = defineStore('capabilities', {
  state: () => ({
    loaded: false,
    loadError: '',
    libraryMode: 'managed' as 'direct' | 'managed',
    directLibraryAlias: null as string | null,
    canScanImport: false,
    direct: false,
    canUpload: false,
    lrcLib: false,
    transcodingAvailable: false,
    transcodingProfiles: ['original'] as string[]
  }),
  actions: {
    reset() {
      loadGeneration += 1
      inFlightLoad = null
      this.loaded = false
      this.loadError = ''
      this.libraryMode = 'managed'
      this.directLibraryAlias = null
      this.canScanImport = false
      this.direct = false
      this.canUpload = false
      this.lrcLib = false
      this.transcodingAvailable = false
      this.transcodingProfiles = ['original']
    },
    async load() {
      if (this.loaded) return
      if (inFlightLoad) return inFlightLoad
      const generation = ++loadGeneration
      this.loadError = ''
      inFlightLoad = (async () => {
        try {
          const { data } = await api.get<{
            libraryMode: 'direct' | 'managed'
            directLibraryAlias?: string | null
            canScanImport?: boolean
            canDirectSync: boolean
            canUpload: boolean
            lrcLibEnabled?: boolean
            transcoding?: {
              enabled?: boolean
              available?: boolean
              profiles?: string[]
            }
          }>('/api/system/capabilities')
          if (generation !== loadGeneration) return
          this.direct = data.canDirectSync
          this.libraryMode = data.libraryMode ?? (this.direct ? 'direct' : 'managed')
          this.directLibraryAlias = data.directLibraryAlias ?? null
          this.canScanImport = data.canScanImport === true
          this.canUpload = data.canUpload
          this.lrcLib = data.lrcLibEnabled === true
          this.transcodingAvailable = data.transcoding?.available === true
          this.transcodingProfiles = Array.isArray(data.transcoding?.profiles) && data.transcoding.profiles.length > 0
            ? data.transcoding.profiles
            : ['original']
          this.loaded = true
          this.loadError = ''
        } catch (error) {
          if (generation !== loadGeneration) return
          this.canUpload = false
          this.loadError = getApiErrorMessage(error, '无法读取服务器能力配置')
        } finally {
          if (generation === loadGeneration) {
            inFlightLoad = null
          }
        }
      })()
      return inFlightLoad
    }
  }
})
