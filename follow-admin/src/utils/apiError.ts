function asRecord(value: unknown): Record<string, unknown> | null {
  return typeof value === 'object' && value !== null
    ? value as Record<string, unknown>
    : null
}

function isHttpClientError(error: unknown, response: Record<string, unknown> | null): boolean {
  const record = asRecord(error)
  return Boolean(record?.isAxiosError || response)
}

function parseResponseData(raw: unknown): Record<string, unknown> | null {
  if (typeof raw === 'string') {
    const trimmed = raw.trim()
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      try {
        return asRecord(JSON.parse(trimmed))
      } catch {
        return null
      }
    }
    return null
  }
  return asRecord(raw)
}

export function getApiErrorMessage(error: unknown, fallback: string): string {
  const response = asRecord(asRecord(error)?.response)
  const data = parseResponseData(response?.data)

  for (const candidate of [data?.message, data?.error]) {
    if (typeof candidate === 'string' && candidate.trim()) {
      return candidate
    }
  }

  const status = typeof response?.status === 'number' ? response.status : undefined
  if (status === 413) {
    return '上传内容超过单次 500 MB 限制，请使用分片文件夹上传。'
  }
  if (status === 429) {
    return '请求过于频繁，请稍后再试。'
  }
  if (status === 502 || status === 503 || status === 504) {
    return '服务暂时不可用或网关超时，请稍后重试。'
  }

  if (isHttpClientError(error, response)) {
    return fallback
  }

  if (error instanceof Error && error.message.trim()) {
    return error.message
  }

  return fallback
}
