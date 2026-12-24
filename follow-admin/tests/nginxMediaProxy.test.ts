import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { fileURLToPath } from 'node:url'

const nginx = readFileSync(
  fileURLToPath(new URL('../nginx.conf', import.meta.url)),
  'utf8'
)

test('proxies API media before matching frontend asset extensions', () => {
  assert.match(nginx, /location \^~ \/api\/ \{/)
  assert.match(nginx, /location = \/\.well-known\/follow \{/)
  assert.match(nginx, /location = \/invite \{/)
  assert.match(nginx, /location \^~ \/invite \{/)
  assert.equal((nginx.match(/proxy_pass\s+http:\/\/follow_api/g) ?? []).length, 5)
  assert.match(nginx, /proxy_set_header\s+Host\s+\$http_host;/)
  assert.doesNotMatch(nginx, /proxy_set_header\s+Host\s+\$host;/)
  assert.match(nginx, /proxy_buffering\s+off;/)
  assert.match(nginx, /proxy_max_temp_file_size\s+0;/)
  assert.match(nginx, /proxy_set_header\s+X-Forwarded-For\s+\$proxy_add_x_forwarded_for;/)
  assert.match(nginx, /proxy_set_header\s+X-Forwarded-Proto\s+\$forwarded_proto;/)
  assert.match(
    nginx,
    /location ~\* \\.\(js\|css\|png\|jpg\|jpeg\|gif\|ico\|svg\|woff\|woff2\)\$/
  )
})
