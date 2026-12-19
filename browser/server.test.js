import { mkdtempSync, mkdirSync, writeFileSync, rmSync, existsSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { x25519 } from '@noble/curves/ed25519.js'
import { device } from './protocol.js'
import test from 'node:test'
import assert from 'node:assert/strict'
import { once } from 'node:events'
import { spawn } from 'node:child_process'
import { WebSocket, WebSocketServer } from 'ws'

test('loopback helper serves only client assets and forwards text for its exact origin', {timeout:10000}, async t => {
  const origin = 'https://test.example.ts.net:8443'
  const mac = new WebSocketServer({host:'127.0.0.1', port:7420})
  t.after(() => mac.close())
  await once(mac, 'listening')
  mac.on('connection', ws => ws.on('message', (data,binary) => {
    assert.equal(binary,false)
    ws.send(data.toString())
  }))
  const home = mkdtempSync(join(tmpdir(), 'c3-test-'))
  t.after(() => rmSync(home, { recursive: true, force: true }))
  const config = join(home, 'Library/Application Support/C3')
  mkdirSync(config, { recursive: true })
  const server = spawn(process.execPath,['server.js'],{env:{...process.env,HOME:home,C3_BROWSER_ORIGIN:origin}})
  t.after(() => server.kill())
  await Promise.race([once(server.stdout,'data'),once(server,'exit').then(() => { throw Error('helper exited') })])
  for (const asset of ['/','/phone.js','/audio.js','/style.css','/server.js']) {
    const response = await fetch('http://127.0.0.1:7431'+asset)
    assert.equal(response.status, asset === '/server.js' ? 404 : 200)
    if (response.ok) assert.equal(response.headers.get('cache-control'),'no-store')
    if (asset === '/') assert.match(response.headers.get('content-security-policy'), /manifest-src 'self'/)
    await response.text()
  }
  const manifest = await fetch('http://127.0.0.1:7431/manifest.webmanifest')
  assert.match(manifest.headers.get('content-type'), /application\/manifest\+json/)
  const app = await manifest.json()
  assert.equal(app.start_url, '/')
  assert.equal(app.display, 'standalone')
  // Exercise the real endpoint with synthetic credentials, without a phone or the user's files.
  const file = join(config, 'browser-pair.json')
  const key = Buffer.from(x25519.keygen().publicKey).toString('base64url')
  const fragment = 'v=2&id=test&k=' + key + '&i=invite&t=' + Buffer.alloc(32, 7).toString('base64url')
  const issue = (id, expires = Date.now() + 60000) => writeFileSync(file, JSON.stringify({
    id, code: '00123456', expires, fragment, origin
  }), { mode: 0o600 })
  const redeem = (body, site = origin) => fetch('http://127.0.0.1:7431/pair', {
    method: 'POST', headers: { origin: site, 'content-type':'text/plain' }, body
  })
  issue('expired', Date.now() - 1)
  assert.equal((await redeem('00123456')).status, 410)
  issue('locked')
  assert.equal((await redeem('00123456', 'https://other.example.ts.net:8443')).status, 403)
  for (let i = 1; i <= 5; ++i) assert.equal((await redeem('00000000')).status, i === 5 ? 429 : 401)
  assert.equal((await redeem('00123456')).status, 410)
  issue('new')
  const replies = await Promise.all([redeem('00123456'), redeem('00123456')])
  assert.deepEqual(replies.map(r => r.status).sort(), [200, 410])
  const result = replies.find(r => r.ok)
  assert.equal(result.headers.get('cache-control'), 'no-store')
  const state = device(new URLSearchParams(await result.text()))()
  assert.equal(state.hello.hello._0.pairing.inviteId, 'invite')
  assert.equal(existsSync(file), false)
  const url = 'ws://127.0.0.1:7431/session'
  const wrong = new WebSocket(url, {origin:'https://other.example.ts.net:8443'})
  await once(wrong,'error')
  const phone = new WebSocket(url,{origin})
  t.after(() => phone.terminate())
  assert.equal(String((await once(phone,'message'))[0]), 'ready')
  phone.send('{"hello":{}}')
  const [data, binary] = await once(phone,'message')
  assert.equal(String(data),'{"hello":{}}')
  assert.equal(binary,false)
  phone.close()
  await once(phone,'close')
})
