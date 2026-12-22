import { createHttpClient } from './httpClient'
import { createInvitationApi } from './invitations'

const {
  api,
  refreshSession,
  setSessionExpiredHandler
} = createHttpClient({ withCredentials: true })
const invitations = createInvitationApi(api)

export {
  refreshSession,
  setSessionExpiredHandler,
  invitations
}

export default api
