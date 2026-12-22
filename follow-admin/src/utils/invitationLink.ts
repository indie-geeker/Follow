export interface InvitationLinkInput {
  origin: string
  token: string
  expiresAt: string
}

const invitationTokenPattern = /^[A-Za-z0-9_-]{43}$/

export function normalizeInvitationOrigin(value: string): string {
  const input = value.trim()
  const authorityMatch = input.match(/^https:\/\/[^/?#]+(.*)$/i)

  try {
    const parsed = new URL(input)
    const suffix = authorityMatch?.[1]
    if (
      !authorityMatch ||
      (suffix !== '' && suffix !== '/') ||
      parsed.protocol !== 'https:' ||
      parsed.origin === 'null' ||
      !parsed.hostname ||
      parsed.username ||
      parsed.password ||
      parsed.search ||
      parsed.hash ||
      /\s/u.test(input)
    ) {
      throw new Error()
    }

    return parsed.origin
  } catch {
    throw new TypeError('请输入不含路径、凭据、查询或片段的 HTTPS 服务器源地址')
  }
}

export function buildInvitationDeepLink(origin: string, token: string): string {
  const normalizedOrigin = normalizeInvitationOrigin(origin)
  validateInvitationToken(token)
  const parameters = new URLSearchParams({ server: normalizedOrigin, token })
  return `follow://join?${parameters.toString()}`
}

export function buildInvitationPageUrl(origin: string, token: string): string {
  const normalizedOrigin = normalizeInvitationOrigin(origin)
  validateInvitationToken(token)
  const fragment = new URLSearchParams({ server: normalizedOrigin, token })
  return `${normalizedOrigin}/invite#${fragment.toString()}`
}

export function redactInvitationUrl(value: string): string {
  return value.replace(/([?&#]token=)[^&#]*/giu, '$1[redacted]')
}

export function formatInvitationExpiry(value: string, timeZone = localTimeZone()): string {
  const date = new Date(value)
  if (!Number.isFinite(date.getTime())) {
    throw new TypeError('邀请到期时间无效')
  }

  const formatter = new Intl.DateTimeFormat('en-CA', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23'
  })
  const parts = Object.fromEntries(
    formatter
      .formatToParts(date)
      .filter(part => part.type !== 'literal')
      .map(part => [part.type, part.value])
  )
  return `${parts.year}-${parts.month}-${parts.day} ${parts.hour}:${parts.minute} ${timeZone}`
}

export function buildInvitationClipboardText(
  input: InvitationLinkInput,
  timeZone = localTimeZone()
): string {
  const origin = normalizeInvitationOrigin(input.origin)
  const deepLink = buildInvitationDeepLink(origin, input.token)
  const pageUrl = buildInvitationPageUrl(origin, input.token)
  const expiry = formatInvitationExpiry(input.expiresAt, timeZone)

  return [
    'Follow 家庭音乐邀请',
    `服务器：${origin}`,
    `有效期至：${expiry}`,
    '',
    `在 Follow 中打开：${deepLink}`,
    `网页邀请：${pageUrl}`
  ].join('\n')
}

function validateInvitationToken(token: string): void {
  if (!invitationTokenPattern.test(token)) {
    throw new TypeError('邀请令牌格式无效')
  }
}

function localTimeZone(): string {
  return Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC'
}
