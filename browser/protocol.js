import { equalBytes } from '@noble/ciphers/utils.js'
import { x25519 } from '@noble/curves/ed25519.js'
import { hmac } from '@noble/hashes/hmac.js'
import { hkdf } from '@noble/hashes/hkdf.js'
import { sha256 } from '@noble/hashes/sha2.js'
import { chacha20poly1305 } from '@noble/ciphers/chacha.js'
import { concatBytes, randomBytes, utf8ToBytes as text } from '@noble/hashes/utils.js'

export function base64(bytes) {
  let s = ''
  for (let i = 0; i < bytes.length; i += 8192) s += String.fromCharCode(...bytes.subarray(i, i + 8192))
  return btoa(s)
}
const decode = s => Uint8Array.from(atob(s.replaceAll('-', '+').replaceAll('_', '/')), c => c.charCodeAt(0))
const mac = (key, ...parts) => hmac(sha256, key, concatBytes(...parts))

function aad(role, seq) {
  const bytes = new Uint8Array(8)
  new DataView(bytes.buffer).setBigUint64(0, BigInt(seq))
  return concatBytes(text(role), bytes)
}

// Matches OtoniCore.SecureChannel. Never advance the receive counter on failed authentication.
export function channel(key, role = 'client') {
  let sent = 0, received = 0
  return {
    seal(value) {
      const nonce = randomBytes(12), seq = ++sent
      const encrypted = chacha20poly1305(key, nonce, aad(role, seq)).encrypt(text(JSON.stringify(value)))
      return { sealed: { _0: { seq, box: base64(concatBytes(nonce, encrypted)) } } }
    },
    open({ sealed: { _0: { seq, box } } }) {
      if (!Number.isSafeInteger(seq) || seq <= received) throw Error('Invalid sequence')
      const bytes = decode(box)
      const cipher = chacha20poly1305(key, bytes.slice(0, 12), aad(role === 'client' ? 'host' : 'client', seq))
      const value = JSON.parse(new TextDecoder().decode(cipher.decrypt(bytes.slice(12))))
      received = seq
      return value
    }
  }
}

// Keep the private key in this tab's memory only. Reconnection uses fresh nonces.
export function device(params) {
  const host = params.get('id'), pub = decode(params.get('k')), token = decode(params.get('t'))
  if (!host || !params.get('i') || params.get('v') !== '2' || token.length < 16) throw Error('Invalid invite')
  const id = crypto.randomUUID(), pair = x25519.keygen()
  const shared = x25519.getSharedSecret(pair.secretKey, pub)
  const key = hkdf(sha256, shared, text('otoni-v1-longterm'), text(host + '|' + id), 32)
  let pairing = { inviteId: params.get('i'), clientPublicKey: base64(pair.publicKey),
    proof: base64(mac(token, pair.publicKey, text(id))) }
  return () => {
    const nonce = randomBytes(32)
    return {
      hello: { hello: { _0: { protocolVersion: 2, deviceId: id, deviceName: 'C3 Browser',
        nonce: base64(nonce), pairing } } },
      authenticate(challenge) {
        const salt = concatBytes(nonce, decode(challenge.nonce))
        if (challenge.hostId !== host || !equalBytes(mac(key, text('host'), salt), decode(challenge.proof)))
          throw Error('Mac verification failed')
        pairing = undefined
        return {
          auth: { auth: { _0: { proof: base64(mac(key, text('client'), salt)) } } },
          session: channel(hkdf(sha256, key, salt, text('otoni-v1-session'), 32))
        }
      }
    }
  }
}
