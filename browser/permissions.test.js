import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'

test('permission changes resume a paired browser without duplicate streams or enabling blocked controls', () => {
  const elements = {}
  const sent = []
  const env = {
    document: {
      getElementById(id) {
        return elements[id] ??= { setAttribute() {}, replaceChildren() {}, close() {}, removeAttribute() {} }
      },
      addEventListener() {}
    },
    history: { replaceState() {} }, location: { hash: '' }, URLSearchParams,
    window: { addEventListener() {} }, WebSocket: { OPEN: 1 }, Option: class {},
    setTimeout() {}, clearTimeout() {}, clearInterval() {}, sent,
  }
  // Drive the real message handler with decoded messages and a fake transport.
  const source = readFileSync('phone.js', 'utf8').replace(/^import .*$/gm, '')
  runInNewContext(source + `
    session = {seal: value => value}
    socket = {readyState: 1, send: value => sent.push(JSON.parse(value)), close() {}}
    globalThis.update = (screenRecording, accessibility) => receive({hostInfo: {_0: {
      supportsCamera: true, supportsLiveSwitch: true, permissions: {screenRecording, accessibility},
      displays: [{id: 1, name: 'Mac', isMain: true}]
    }}})
    globalThis.idle = () => receive({hostEvent: {_0: {skydive: {_0: {buttons: []}}}}})
  `, env)
  env.update(false, false)
  assert.match(elements.status.textContent, /waiting for Screen Recording/)
  assert.equal(sent.length, 0)
  env.update(true, false)
  assert.ok(sent[0].startStream)
  env.idle()
  assert.equal(elements.touch.disabled, true)
  assert.equal(elements.type.disabled, true)
  env.update(true, true)
  assert.equal(elements.touch.disabled, false)
  env.update(true, false)
  assert.equal(elements.touch.disabled, true)
  assert.equal(sent.length, 1)
  env.update(false, false)
  assert.ok(sent[1].bye)
})
