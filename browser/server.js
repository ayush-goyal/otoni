import { pairingHandler } from './pairing.js'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { createServer } from 'node:http'
import { readFileSync } from 'node:fs'
import { build } from 'esbuild'
import { WebSocket, WebSocketServer } from 'ws'

const origin = process.env.C3_BROWSER_ORIGIN
if (!/^https:\/\/[a-z0-9.-]+\.ts\.net:8443$/i.test(origin)) throw Error('Start with tools/browser-mac.sh')
const licenses = ['ciphers', 'curves', 'hashes'].map(pkg =>
  readFileSync('node_modules/@noble/' + pkg + '/LICENSE', 'utf8')).join('\n')
const bundle = await build({ banner: { js: '/*!\n' + licenses + '\n*/' }, entryPoints: ['phone.js'], bundle: true, write: false, minify: true })
const files = new Map([
  ['/manifest.webmanifest', ['application/manifest+json', readFileSync('manifest.webmanifest')]],
  ['/audio.js', ['text/javascript', readFileSync('audio.js')]],
  ['/', ['text/html', readFileSync('index.html')]],
  ['/phone.js', ['text/javascript', bundle.outputFiles[0].contents]],
  ['/style.css', ['text/css', readFileSync('style.css')]]
])
const pair = pairingHandler(join(homedir(), 'Library/Application Support/C3/browser-pair.json'), origin)
const server = createServer((req, res) => {
  if (req.url === '/pair') return pair(req, res)
  const file = files.get(req.url)
  if (!file || req.method !== 'GET') return res.writeHead(404).end()
  res.writeHead(200, {
    'Content-Type': file[0] + '; charset=utf-8',
    'Cache-Control': 'no-store',
    'Referrer-Policy': 'no-referrer',
    'X-Content-Type-Options': 'nosniff',
    'Content-Security-Policy': "default-src 'none'; manifest-src 'self'; script-src 'self'; style-src 'self'; img-src data:; media-src blob:; connect-src 'self' wss:; frame-ancestors 'none'; base-uri 'none'"
  }).end(file[1])
})
const sockets = new WebSocketServer({ noServer: true, maxPayload: 512 * 1024 })
server.on('upgrade', (req, socket, head) => {
  if (req.url !== '/session' || req.headers.origin !== origin || sockets.clients.size >= 8) return socket.destroy()
  sockets.handleUpgrade(req, socket, head, phone => {
    // Only forward to C3 on this Mac. No host or port is accepted from the browser.
    const mac = new WebSocket('ws://127.0.0.1:7420/', { maxPayload: 8 << 20, perMessageDeflate: false })
    const close = () => { phone.terminate(); mac.terminate() }
    for (const [from, to] of [[mac, phone], [phone, mac]]) {
      from.on('close', close).on('error', close)
      from.on('message', (data, binary) => {
        if (binary || to.readyState !== WebSocket.OPEN || to.bufferedAmount > 4 << 20) return close()
        to.send(data, { binary: false })
      })
    }
    mac.on('open', () => phone.send('ready'))
  })
})
server.listen(7431, '127.0.0.1', () => console.log('C3 browser helper ready on loopback port 7431.'))
