import type {
  UploadProgressEvent,
  UploadRequestHandler,
  UploadRequestOptions
} from 'element-plus/es/components/upload/src/upload'
import api from './index'
import musicImports from './musicImports'
import { createRequestId } from '@/utils/requestId'

const UPLOAD_TIMEOUT_MS = 660_000

function appendUploadData(formData: FormData, data: UploadRequestOptions['data']): void {
  for (const [key, value] of Object.entries(data)) {
    if (!Array.isArray(value)) {
      formData.append(key, value)
    } else if (value[0] instanceof Blob) {
      formData.append(key, value[0], value[1])
    } else {
      for (const item of value) formData.append(key, item)
    }
  }
}

export function createApiUpload(getUrl: () => string): UploadRequestHandler {
  return async (options) => {
    const formData = new FormData()
    appendUploadData(formData, options.data)
    formData.append(options.filename, options.file)

    const response = await api.post(getUrl(), formData, {
      timeout: UPLOAD_TIMEOUT_MS,
      onUploadProgress(event) {
        const progressEvent = new ProgressEvent('progress', {
          lengthComputable: event.total !== undefined,
          loaded: event.loaded,
          total: event.total ?? 0
        }) as UploadProgressEvent
        progressEvent.percent = event.total
          ? Math.min(100, Math.round((event.loaded * 100) / event.total))
          : 0
        options.onProgress(progressEvent)
      }
    })
    return response.data
  }
}

export function createMusicImportUpload(): UploadRequestHandler {
  return async (options) => {
    const accepted = await musicImports.uploadBrowserFile(
      options.file,
      createRequestId(),
      (loaded, total) => {
        const progressEvent = new ProgressEvent('progress', {
          lengthComputable: total !== undefined,
          loaded,
          total: total ?? 0
        }) as UploadProgressEvent
        progressEvent.percent = total
          ? Math.min(100, Math.round((loaded * 100) / total))
          : 0
        options.onProgress(progressEvent)
      }
    )
    return accepted
  }
}
