import assert from 'node:assert/strict'
import test from 'node:test'

import { getApiErrorMessage } from '../src/utils/apiError.ts'

test('uses the API envelope message for HTTP authentication errors', () => {
  const error = {
    response: {
      status: 401,
      data: { code: 401, message: '邮箱或密码错误' }
    }
  }

  assert.equal(getApiErrorMessage(error, '登录失败'), '邮箱或密码错误')
})

test('falls back through legacy errors and ordinary Error instances', () => {
  assert.equal(
    getApiErrorMessage({ response: { data: { error: '旧版错误' } } }, '失败'),
    '旧版错误'
  )
  assert.equal(getApiErrorMessage(new Error('网络不可用'), '失败'), '网络不可用')
  assert.equal(getApiErrorMessage(null, '登录失败'), '登录失败')
})

test('maps non-JSON HTTP gateway and Axios errors to localized messages instead of raw English', () => {
  const gatewayError = Object.assign(new Error('Request failed with status code 502'), {
    isAxiosError: true,
    response: { status: 502, data: '<html>502 Bad Gateway</html>' }
  })
  assert.match(getApiErrorMessage(gatewayError, '加载失败'), /服务暂时不可用/)

  const rateLimitError = Object.assign(new Error('Request failed with status code 429'), {
    isAxiosError: true,
    response: { status: 429, data: '' }
  })
  assert.match(getApiErrorMessage(rateLimitError, '加载失败'), /请求过于频繁/)

  const networkError = Object.assign(new Error('Network Error'), { isAxiosError: true })
  assert.equal(getApiErrorMessage(networkError, '无法连接服务器'), '无法连接服务器')
})
