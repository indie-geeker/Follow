import type {
  InvitationApiEnvelope,
  InvitationIssueRequest,
  InvitationIssueResult,
  InvitationListItem
} from '@/types/invitation'

interface InvitationHttpClient {
  get: <T = unknown>(
    url: string,
    config?: { params?: Record<string, unknown> }
  ) => Promise<{ data: InvitationApiEnvelope<T> }>
  post: <T = unknown>(
    url: string,
    body?: unknown
  ) => Promise<{ data: InvitationApiEnvelope<T> }>
}

export function createInvitationApi(client: InvitationHttpClient) {
  return {
    async issue(request: InvitationIssueRequest): Promise<InvitationIssueResult> {
      const response = await client.post<InvitationIssueResult>('/api/admin/invitations', request)
      if (response.data.code !== 0 || !response.data.data) {
        throw new Error(response.data.message || '创建邀请失败')
      }

      return response.data.data
    },
    async list(limit = 50): Promise<InvitationListItem[]> {
      const response = await client.get<InvitationListItem[]>('/api/admin/invitations', {
        params: { limit }
      })
      if (response.data.code !== 0 || !Array.isArray(response.data.data)) {
        throw new Error(response.data.message || '加载邀请列表失败')
      }

      return response.data.data
    },
    async revoke(id: string): Promise<void> {
      const response = await client.post(`/api/admin/invitations/${encodeURIComponent(id)}/revoke`)
      if (response.data.code !== 0) {
        throw new Error(response.data.message || '撤销邀请失败')
      }
    }
  }
}
