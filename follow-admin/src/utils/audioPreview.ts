export interface AudioPreviewElement {
  src: string
  load(): void
  play(): Promise<void> | void
  pause(): void
  removeAttribute(name: string): void
}

export interface AudioPreviewRecoveryOptions {
  refreshSession: () => Promise<void>
  onFatalError?: () => void
}

export type AudioPreviewRecoveryResult = 'recovered' | 'ignored' | 'failed'

export function buildTrackStreamUrl(trackId: string): string {
  return `/api/tracks/${trackId}/stream`
}

export function createAudioPreviewRecovery(options: AudioPreviewRecoveryOptions) {
  const refreshedUrls = new Set<string>()

  async function handleError(
    url: string,
    audio: AudioPreviewElement | null | undefined,
    isStillActive: () => boolean = () => true
  ): Promise<AudioPreviewRecoveryResult> {
    if (!url || !isStillActive()) return 'ignored'

    if (!refreshedUrls.has(url)) {
      refreshedUrls.add(url)
      try {
        await options.refreshSession()
        if (!isStillActive()) return 'ignored'

        if (audio) {
          audio.removeAttribute('src')
          audio.load()
          audio.src = url
          audio.load()
          try {
            await audio.play()
          } catch {
            // Browser autoplay policies may still require pressing play on the native control.
          }
        }
        return 'recovered'
      } catch {
        // Shared refresh handler redirects when the cookie session can no longer be renewed.
      }
    }

    if (isStillActive()) {
      options.onFatalError?.()
    }
    return 'failed'
  }

  function reset(url?: string): void {
    if (url) {
      refreshedUrls.delete(url)
    } else {
      refreshedUrls.clear()
    }
  }

  return {
    handleError,
    reset
  }
}
