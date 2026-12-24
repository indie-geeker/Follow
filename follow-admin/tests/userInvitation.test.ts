import assert from 'node:assert/strict'
import test from 'node:test'
import { createInvitationApi } from '../src/api/invitations.ts'
import {
  buildInvitationClipboardText,
  buildInvitationDeepLink,
  buildInvitationPageUrl,
  formatInvitationExpiry,
  normalizeInvitationOrigin,
  redactInvitationUrl
} from '../src/utils/invitationLink.ts'

const origin = 'https://music.example.com'
const token = '2C3K9oBvFn3xqPq8SXrzgw0vBDo0oyDGjDODstbuP_I'
const expiresAt = '2026-09-04T18:30:00.000Z'

test('normalizes a trusted HTTPS server origin', () => {
  assert.equal(
    normalizeInvitationOrigin('  HTTPS://Music.Example.COM:443/  '),
    origin
  )
  assert.equal(
    normalizeInvitationOrigin('https://music.example.com:8443'),
    'https://music.example.com:8443'
  )
})

test('rejects origins with insecure or non-origin components', () => {
  for (const value of [
    'http://music.example.com',
    'https://user:password@music.example.com',
    'https://music.example.com/admin',
    'https://music.example.com?token=secret',
    'https://music.example.com#fragment',
    'https://music.example.com/%2e%2e/admin',
    'https://music .example.com'
  ]) {
    assert.throws(() => normalizeInvitationOrigin(value), /HTTPS 服务器源地址/)
  }
})

test('builds a bounded follow join URI and fragment-only invitation page URL', () => {
  const deepLink = buildInvitationDeepLink(origin, token)
  const pageUrl = buildInvitationPageUrl(origin, token)

  assert.equal(
    deepLink,
    `follow://join?server=https%3A%2F%2Fmusic.example.com&token=${token}`
  )
  assert.equal(
    pageUrl,
    `https://music.example.com/invite#server=https%3A%2F%2Fmusic.example.com&token=${token}`
  )
  assert.doesNotMatch(pageUrl.split('#')[0]!, /token|2C3K9o/)
  assert.throws(() => buildInvitationDeepLink(origin, 'short'), /邀请令牌/)
})

test('redacts invitation secrets in either query or fragment', () => {
  assert.equal(
    redactInvitationUrl(buildInvitationDeepLink(origin, token)),
    'follow://join?server=https%3A%2F%2Fmusic.example.com&token=[redacted]'
  )
  assert.equal(
    redactInvitationUrl(buildInvitationPageUrl(origin, token)),
    'https://music.example.com/invite#server=https%3A%2F%2Fmusic.example.com&token=[redacted]'
  )
})

test('formats explicit expiry and composes copyable invitation text', () => {
  assert.equal(formatInvitationExpiry(expiresAt, 'UTC'), '2026-09-04 18:30 UTC')

  const text = buildInvitationClipboardText({ origin, token, expiresAt }, 'UTC')
  assert.match(text, /Follow 家庭音乐邀请/)
  assert.match(text, /服务器：https:\/\/music\.example\.com/)
  assert.match(text, /有效期至：2026-09-04 18:30 UTC/)
  assert.match(text, /follow:\/\/join\?server=/)
  assert.match(text, /https:\/\/music\.example\.com\/invite#/)
  assert.equal(text.match(new RegExp(token, 'g'))?.length, 2)
})

test('invitation API posts, lists, and revokes typed invitations', async () => {
  const calls: Array<{ method: string; url: string; body?: unknown }> = []
  const invitationId = 'f1ea6ebc-2f20-442a-ad56-fe921d77aa99'
  const invitationApi = createInvitationApi({
    async get<T>(url: string) {
      calls.push({ method: 'GET', url })
      return {
        data: {
          code: 0,
          message: 'OK',
          data: [{
            id: invitationId,
            role: 'Member',
            intendedEmail: 'family@example.com',
            status: 'pending',
            createdAt: '2026-09-02T18:30:00.000Z',
            expiresAt,
            usedAt: null,
            revokedAt: null
          }] as T
        }
      }
    },
    async post<T>(url: string, body?: unknown) {
      calls.push({ method: 'POST', url, body })
      if (url.endsWith('/revoke')) {
        return {
          data: {
            code: 0,
            message: '邀请已撤销',
            data: undefined as T
          }
        }
      }
      return {
        data: {
          code: 0,
          message: '邀请已创建',
          data: {
            id: invitationId,
            token,
            role: 'Member',
            intendedEmail: 'family@example.com',
            expiresAt
          } as T
        }
      }
    }
  })

  const result = await invitationApi.issue({
    role: 'Member',
    intendedEmail: 'family@example.com',
    expiresInHours: 48
  })
  const items = await invitationApi.list(20)
  await invitationApi.revoke(invitationId)

  assert.deepEqual(calls, [
    {
      method: 'POST',
      url: '/api/admin/invitations',
      body: {
        role: 'Member',
        intendedEmail: 'family@example.com',
        expiresInHours: 48
      }
    },
    {
      method: 'GET',
      url: '/api/admin/invitations'
    },
    {
      method: 'POST',
      url: `/api/admin/invitations/${invitationId}/revoke`,
      body: undefined
    }
  ])
  assert.equal(result.token, token)
  assert.equal(result.expiresAt, expiresAt)
  assert.equal(items.length, 1)
  assert.equal(items[0]?.status, 'pending')
})
