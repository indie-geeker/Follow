import type { AxiosInstance } from 'axios'
import type { CreateFolderUpload, FolderUpload, FolderUploadFile, FolderUploadFilePage, UploadedPart, UploadFileManifest } from '../types/musicImportFolderUpload.ts'

const base = '/api/admin/music-imports/folder-uploads'
export function createFolderUploadApi(client: Pick<AxiosInstance, 'get' | 'post' | 'put'>) {
  const config = (signal?: AbortSignal) => ({ signal, timeout: 660_000 })
  return {
    async create(request: CreateFolderUpload, signal?: AbortSignal): Promise<FolderUpload> {
      return (await client.post<FolderUpload>(base, request, config(signal))).data
    },
    async get(id: string, signal?: AbortSignal): Promise<FolderUpload> {
      return (await client.get<FolderUpload>(`${base}/${id}`, config(signal))).data
    },
    async register(id: string, files: UploadFileManifest[], signal?: AbortSignal): Promise<FolderUpload> {
      return (await client.post<FolderUpload>(`${base}/${id}/files`, { files }, config(signal))).data
    },
    async seal(id: string, signal?: AbortSignal): Promise<FolderUpload> {
      return (await client.post<FolderUpload>(`${base}/${id}/seal`, undefined, config(signal))).data
    },
    async files(id: string, page: number, signal?: AbortSignal): Promise<FolderUploadFilePage> {
      return (await client.get<FolderUploadFilePage>(`${base}/${id}/files`, { ...config(signal), params: { page, pageSize: 100 } })).data
    },
    async file(id: string, fileId: string, signal?: AbortSignal): Promise<FolderUploadFile> {
      return (await client.get<FolderUploadFile>(`${base}/${id}/files/${fileId}`, config(signal))).data
    },
    async part(id: string, fileId: string, partNumber: number, data: Blob, sha256: string, signal?: AbortSignal,
      onProgress?: (loaded: number) => void): Promise<UploadedPart> {
      return (await client.put<UploadedPart>(`${base}/${id}/files/${fileId}/parts/${partNumber}`, data, {
        ...config(signal), headers: { 'Content-Type': 'application/octet-stream', 'X-Chunk-SHA256': sha256 },
        onUploadProgress: event => onProgress?.(event.loaded)
      })).data
    },
    async completeFile(id: string, fileId: string, signal?: AbortSignal, sidecar?: File): Promise<FolderUploadFile> {
      let encoded: string | undefined
      if (sidecar) {
        const bytes = new Uint8Array(await sidecar.arrayBuffer())
        let binary = ''
        for (let index = 0; index < bytes.length; index += 8192) {
          binary += String.fromCharCode(...bytes.subarray(index, index + 8192))
        }
        encoded = btoa(binary)
      }
      return (await client.post<FolderUploadFile>(`${base}/${id}/files/${fileId}/complete`,
        encoded ? { sidecar: encoded } : undefined, config(signal))).data
    },
    async complete(id: string, signal?: AbortSignal): Promise<FolderUpload> {
      return (await client.post<FolderUpload>(`${base}/${id}/complete`, undefined, config(signal))).data
    },
    async cancel(id: string): Promise<FolderUpload> {
      return (await client.post<FolderUpload>(`${base}/${id}/cancel`, undefined, config())).data
    }
  }
}
export type FolderUploadApi = ReturnType<typeof createFolderUploadApi>
