import assert from 'node:assert/strict'
import test from 'node:test'

import { isConfirmDismissed } from '../src/utils/confirm.ts'

test('isConfirmDismissed matches Element Plus cancel and close rejections only', () => {
  assert.equal(isConfirmDismissed('cancel'), true)
  assert.equal(isConfirmDismissed('close'), true)

  assert.equal(isConfirmDismissed('confirm'), false)
  assert.equal(isConfirmDismissed(''), false)
  assert.equal(isConfirmDismissed(new Error('network error')), false)
  assert.equal(isConfirmDismissed({ response: { status: 500 } }), false)
  assert.equal(isConfirmDismissed(null), false)
  assert.equal(isConfirmDismissed(undefined), false)
})
