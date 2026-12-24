export interface ArtistRef {
  id: string
  name: string
}

export interface AlbumRef {
  id: string
  title: string
}

export interface Artist {
  id: string
  name: string
  bio?: string | null
  coverUrl?: string | null
  trackCount?: number
}

export interface Album {
  id: string
  title: string
  year?: number | null
  coverUrl?: string | null
  artist?: ArtistRef | null
  artistId?: string | null
  trackCount?: number
}

export interface Tag {
  id: string
  name: string
  category: string | null
  coverUrl: string | null
  trackCount: number
  createdAt: string
}

export interface Track {
  id: string
  title: string
  artist?: { id?: string; name: string } | null
  album?: { id?: string; title: string } | null
  coverUrl?: string | null
  lyricsUrl?: string | null
  missingSince?: string | null
  externalLyrics?: boolean
  lyricsInstrumental?: boolean
  lyricsFormat?: string | null
  trackNumber?: number | null
  discNumber?: number | null
  format?: string
  durationSeconds?: number
  metadataLocked?: boolean
}

export interface TrackEditForm {
  id: string
  title: string
  artistId: string
  albumId: string
  coverUrl: string
  lyricsUrl: string
  tagIds: string[]
  metadataLocked?: boolean
  externalLyrics?: boolean
  lyricsInstrumental?: boolean
}

export interface SessionInfo {
  id: string
  deviceName?: string | null
  clientType?: string | null
  createdAt: string
  lastUsedAt: string
  expiresAt: string
  isCurrent: boolean
  ipAddress?: string | null
}

export interface AdminUser {
  id: string
  username: string
  email: string
  role: 'Admin' | 'Member'
  playlistCount: number
  favoriteCount: number
}

export interface DashboardStats {
  totalTracks: number
  totalArtists: number
  totalAlbums: number
  totalUsers: number
}

export interface PagedResult<T> {
  items: T[]
  totalCount: number
  page: number
  pageSize: number
  totalPages?: number
}

export interface TrackPageResponse {
  tracks: Track[]
  totalCount: number
}

export interface AdminUserPageResponse {
  users: AdminUser[]
  totalCount: number
}

export interface CoverUploadResponse {
  coverUrl?: string | null
}

export interface LyricsUploadResponse {
  lyricsUrl?: string | null
  missingSince?: string | null
  externalLyrics?: boolean
}
