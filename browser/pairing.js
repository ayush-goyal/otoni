import { readFileSync, unlinkSync } from 'node:fs'
import { timingSafeEqual } from 'node:crypto'

// Only the Mac app can issue a code. One budget across all browsers, no secrets in URLs.
export function pairingHandler(path, origin) {
  let current, attempts = 0
  return async (req, res) => {
    res.setHeader('Cache-Control', 'no-store')
    const fail = status => res.writeHead(status).end()
    if (req.method !== 'POST' || req.headers.origin !== origin ||
        req.headers['content-type']?.split(';')[0] !== 'text/plain') return fail(403)
    let code = ''
    try {
      for await (const chunk of req) {
        code += chunk
        if (code.length > 8) return fail(400)
      }
      if (!/^[0-9]{8}$/.test(code)) return fail(400)
      // No await between reading and consuming the grant.
      const grant = JSON.parse(readFileSync(path, 'utf8'))
      if (grant.origin !== origin || !Number.isSafeInteger(grant.expires) ||
          grant.expires <= Date.now() || grant.expires > Date.now() + 120000) return fail(410)
      if (current !== grant.id) {
        current = grant.id
        attempts = 0
      }
      if (++attempts > 5) return fail(429)
      if (!timingSafeEqual(Buffer.from(code), Buffer.from(grant.code))) {
        if (attempts === 5) { unlinkSync(path); return fail(429) }
        return fail(401)
      }
      unlinkSync(path)
      res.writeHead(200, {'Content-Type':'text/plain'}).end(grant.fragment)
    } catch { return fail(410) }
  }
}
