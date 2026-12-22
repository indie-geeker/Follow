import type {
  InvitationApiEnvelope,
  InvitationIssueRequest,
  InvitationIssueResult
} from '@/types/invitation'

interface InvitationHttpClient {
  post: (
    url: string,
    body: InvitationIssueRequest
  ) => Promise<{ data: InvitationApiEnvelope<InvitationIssueResult> }>
}

export function createInvitationApi(client: InvitationHttpClient) {
  return {
    async issue(request: InvitationIssueRequest): Promise<InvitationIssueResult> {
      const response = await client.post('/api/admin/invitations', request)
      if (response.data.code !== 0 || !response.data.data) {
        throw new Error(response.data.message || '创建邀请失败')
      }

      return response.data.data
    }
  }
}
