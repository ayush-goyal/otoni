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
  const server = spawn(process.execPath,['server.js'],{env:{...process.env,C3_BROWSER_ORIGIN:origin}})
  t.after(() => server.kill())
  await Promise.race([once(server.stdout,'data'),once(server,'exit').then(() => { throw Error('helper exited') })])
  for (const asset of ['/','/phone.js','/audio.js','/style.css','/server.js']) {
    const response = await fetch('http://127.0.0.1:7431'+asset)
    assert.equal(response.status, asset === '/server.js' ? 404 : 200)
    if (response.ok) assert.equal(response.headers.get('cache-control'),'no-store')
    await response.text()
  }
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
