import assert from 'node:assert/strict'
import test from 'node:test'

import { createRequestId } from '../src/utils/requestId.ts'

const UUID_V4_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/

test('createRequestId uses crypto.randomUUID when available', () => {
  const id = createRequestId({
    randomUUID: () => '11111111-2222-4333-8444-555555555555',
    getRandomValues: () => {
      throw new Error('fallback should not be called')
    }
  })

  assert.equal(id, '11111111-2222-4333-8444-555555555555')
})

test('createRequestId falls back to RFC-4122 v4 UUID via getRandomValues when randomUUID is missing', () => {
  const randomId = createRequestId({
    getRandomValues: (bytes) => globalThis.crypto.getRandomValues(bytes)
  })
  assert.match(randomId, UUID_V4_PATTERN)

  const zeroFilled = createRequestId({
    getRandomValues: (bytes) => {
      bytes.fill(0x00)
      return bytes
    }
  })
  assert.equal(zeroFilled, '00000000-0000-4000-8000-000000000000')

  const maxFilled = createRequestId({
    getRandomValues: (bytes) => {
      bytes.fill(0xff)
      return bytes
    }
  })
  assert.equal(maxFilled, 'ffffffff-ffff-4fff-bfff-ffffffffffff')
})
