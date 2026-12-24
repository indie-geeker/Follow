import { createHttpClient } from './httpClient'
import { createInvitationApi } from './invitations'

const {
  api,
  refreshSession,
  setSessionExpiredHandler,
  resetSessionExpiredNotification
} = createHttpClient({ withCredentials: true })
const invitations = createInvitationApi(api)

export {
  refreshSession,
  setSessionExpiredHandler,
  resetSessionExpiredNotification,
  invitations
}

export default api
