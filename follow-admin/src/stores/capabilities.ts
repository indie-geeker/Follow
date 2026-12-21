import { defineStore } from 'pinia'
import api from '@/api'

let inFlightLoad: Promise<void> | null = null

export const useCapabilitiesStore = defineStore('capabilities', {
  state: () => ({
    loaded: false,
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
      inFlightLoad = null
      this.loaded = false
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
        } catch {
          this.canUpload = false
        } finally {
          inFlightLoad = null
        }
      })()
      return inFlightLoad
    }
  }
})
