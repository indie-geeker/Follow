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

export interface InvitationApiEnvelope<T> {
  code: number
  message: string
  data: T
  errorCode?: string | null
}
