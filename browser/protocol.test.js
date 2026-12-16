import test from 'node:test'
import assert from 'node:assert/strict'
import { createHmac, createPublicKey, generateKeyPairSync, diffieHellman, hkdfSync, randomBytes, createDecipheriv } from 'node:crypto'
import { channel, device } from './protocol.js'

test('Swift-compatible X25519 pairing, challenge, session and reconnect', () => {
  const host = generateKeyPairSync('x25519')
  const token = randomBytes(32)
  const connect = device(new URLSearchParams({ id: 'mac', i: 'invite', v: '2',
    k: host.publicKey.export({format:'jwk'}).x, t: token.toString('base64url') }))
  const attempt = connect()
  const hello = attempt.hello.hello._0
  const pub = Buffer.from(hello.pairing.clientPublicKey, 'base64')
  const client = createPublicKey({key: {kty:'OKP', crv:'X25519', x:pub.toString('base64url')}, format:'jwk'})
  assert.equal(hello.pairing.proof, createHmac('sha256',token).update(pub).update(hello.deviceId).digest('base64'))
  const shared = diffieHellman({privateKey:host.privateKey,publicKey:client})
  const key = hkdfSync('sha256', shared, 'otoni-v1-longterm', 'mac|' + hello.deviceId, 32)
  const nonce = randomBytes(32)
  const salt = Buffer.concat([Buffer.from(hello.nonce, 'base64'),nonce])
  const proof = role => createHmac('sha256',key).update(role).update(salt).digest('base64')
  const challenge = {hostId:'mac',nonce:nonce.toString('base64'),proof:proof('host')}
  assert.throws(() => attempt.authenticate({...challenge, proof:proof('client')}))
  assert.throws(() => attempt.authenticate({...challenge, hostId:'other'}))
  const {session, auth} = attempt.authenticate(challenge)
  assert.equal(auth.auth._0.proof, proof('client'))
  const box = Buffer.from(session.seal({selectDisplay:{id:7}}).sealed._0.box, 'base64')
  const sessionKey = hkdfSync('sha256',key,salt,'otoni-v1-session',32)
  const cipher = createDecipheriv('chacha20-poly1305',sessionKey,box.subarray(0,12),{authTagLength:16})
  cipher.setAAD(Buffer.concat([Buffer.from('client'),Buffer.from('0000000000000001','hex')]))
  cipher.setAuthTag(box.subarray(-16))
  assert.deepEqual(JSON.parse(Buffer.concat([cipher.update(box.subarray(12,-16)),cipher.final()])),{selectDisplay:{id:7}})
  const next = connect()
  assert.equal(next.hello.hello._0.pairing, undefined)
  assert.notEqual(next.hello.hello._0.nonce,hello.nonce)
  assert.throws(() => next.authenticate(challenge))
})

test('reject replay, reflection and forged sequence without advancing receive state', () => {
  const key = randomBytes(32), phone = channel(key), host = channel(key,'host')
  const frame = host.seal({cameraAck:{}})
  assert.throws(() => host.open(frame))
  const forged = structuredClone(frame)
  forged.sealed._0.seq = 99
  assert.throws(() => phone.open(forged))
  assert.deepEqual(phone.open(frame), {cameraAck:{}})
  assert.throws(() => phone.open(frame))
})

test('worklet produces 25 mono PCM packets per second at common hardware rates', async () => {
  const {runInNewContext} = await import('node:vm')
  const {readFileSync} = await import('node:fs')
  for (const sampleRate of [44100,48000]) {
    let processor
    const packets = []
    runInNewContext(readFileSync('audio.js','utf8'), {
      sampleRate, AudioWorkletProcessor: class { port = {postMessage:data => packets.push(data)} },
      registerProcessor: (_,PCM) => { processor = new PCM() }
    })
    processor.process([[new Float32Array(sampleRate).fill(0.5)]])
    assert.equal(packets.length,25)
    for (const packet of packets) {
      assert.equal(packet.byteLength,1280)
      assert.equal(new Int16Array(packet)[0],16383)
    }
  }
})
