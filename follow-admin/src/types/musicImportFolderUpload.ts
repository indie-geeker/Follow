export interface FolderUpload {
  id: string
  batchId: string
  folderName: string
  expectedFileCount: number
  totalBytes: number
  registeredFileCount: number
  completedFileCount: number
  uploadedBytes: number
  chunkSize: number
  concurrency: number
  manifestSealed: boolean
  status: 'uploading' | 'paused' | 'completed' | 'cancelled' | 'expired'
  expiresAt: string
}
export interface UploadFileManifest {
  relativePath: string
  length: number
  lastModifiedMilliseconds: number
}
export interface UploadedPart { partNumber: number; length: number; sha256: string }
export interface FolderUploadFile extends UploadFileManifest {
  id: string
  completed: boolean
  parts: UploadedPart[]
}
export interface FolderUploadFilePage { files: FolderUploadFile[]; page: number; pageSize: number; totalCount: number }
export interface CreateFolderUpload {
  clientRequestId: string
  folderName: string
  fileCount: number
  totalBytes: number
}
