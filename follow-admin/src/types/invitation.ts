export type InvitationRole = 'Admin' | 'Member'

export interface InvitationIssueRequest {
  intendedEmail: string | null
  role: InvitationRole
  expiresInHours: number
}

export interface InvitationIssueResult {
  id: string
  token: string
  role: InvitationRole
  intendedEmail: string | null
  expiresAt: string
}

export type InvitationStatus = 'pending' | 'used' | 'revoked' | 'expired'

export interface InvitationListItem {
  id: string
  role: InvitationRole
  intendedEmail: string | null
  status: InvitationStatus
  createdAt: string
  expiresAt: string
  usedAt: string | null
  revokedAt: string | null
}

export interface InvitationApiEnvelope<T> {
  code: number
  message: string
  data: T
  errorCode?: string | null
}
