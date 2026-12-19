import { base64, device, rememberedDevice } from './protocol.js'
import { trustedDevice } from './trusted.js'

const byId = id => document.getElementById(id)
const [join, controls, displays, camera, share, mic, live, screen] =
  ['join','controls','displays','camera','share','mic','live','screen'].map(byId)
const status = message => { byId('status').textContent = message }
// Fullscreen the document so the controls and Type dialog stay with the stream.
// Safari can restrict element fullscreen. Keep the same layout in that case.
const expand = byId('expand')
const root = document.documentElement
function setExpanded(active) {
  root.classList.toggle('expanded', active)
  expand.setAttribute('aria-pressed', String(active))
  expand.textContent = active ? 'Exit full screen' : 'Full screen'
}
expand.onclick = async () => {
  if (root.classList.contains('expanded')) {
    if (document.fullscreenElement) {
      try { await document.exitFullscreen() } catch { return }
    }
    setExpanded(false)
    return
  }
  setExpanded(true)
  if (document.fullscreenEnabled && root.requestFullscreen) {
    try { await root.requestFullscreen() } catch { /* Keep the viewport layout. */ }
  }
}
document.addEventListener('fullscreenchange', () => setExpanded(document.fullscreenElement === root))
if (window.matchMedia?.('(display-mode: standalone)').matches || window.navigator?.standalone) setExpanded(true)

const params = new URLSearchParams(location.hash.slice(1))
history.replaceState(null, '', '/')
let handshake, socket, session, peer, fallback, selected, switchTimer, reconnect
let candidates = []
let retries = 0, paired = false, ended = false, snapshots = false
let cameraPending = false
let micTurn = 0, cameraTurn = 0, audio, input, captureTimer, cameraStream

function send(value) {
  if (session && socket?.readyState === WebSocket.OPEN) socket.send(JSON.stringify(session.seal(value)))
}
const inputEvent = event => send({ input: { _0: event } })
const voice = event => inputEvent({ voice: { _0: event } })
function stopTracks(stream) { stream?.getTracks().forEach(track => track.stop()) }
function mute() {
  micTurn++
  if (input) {
    voice({ end: {} })
    status('Phone muted · check Skydive on the Mac')
  }
  stopTracks(input)
  input = null
  audio?.close().catch(() => {})
  audio = null
  mic.textContent = 'Talk'
  mic.setAttribute('aria-pressed', 'false')
}
function hideCamera() {
  cameraTurn++
  cameraPending = false
  clearInterval(captureTimer)
  stopTracks(cameraStream)
  cameraStream = camera.srcObject = null
  camera.hidden = true
  share.setAttribute('aria-pressed', 'false')
  share.textContent = 'Camera'
  send({ camera: {} })
}
let clicking = false, working = false, canControl = false, streamRequested = false
const touch = byId('touch'), dialog = byId('keyboard'), draft = byId('draft')
function setClicking(value) {
  clicking = value
  touch.setAttribute('aria-pressed', String(value))
  touch.textContent = value ? 'Clicks on' : 'Tap to click'
}
touch.onclick = () => setClicking(!clicking)
for (const display of [screen, live]) {
  display.onclick = event => {
    if (!clicking || working || controls.disabled || switchTimer) return
    const rect = display.getBoundingClientRect()
    const width = display.videoWidth || display.naturalWidth
    const height = display.videoHeight || display.naturalHeight
    if (!width || !height) return
    const scale = Math.min(rect.width / width, rect.height / height)
    const x = .5 + (event.clientX - rect.left - rect.width / 2) / (width * scale)
    const y = .5 + (event.clientY - rect.top - rect.height / 2) / (height * scale)
    if (x < 0 || x > 1 || y < 0 || y > 1) return
    for (const down of [true, false]) inputEvent({ pointerButton: { button:'left', down, x, y } })
  }
}
byId('type').onclick = () => { dialog.returnValue = 'cancel'; dialog.showModal(); draft.focus() }
dialog.onclose = () => {
  if (canControl && dialog.returnValue === 'send' && draft.value && !working && !controls.disabled && !switchTimer)
    inputEvent({ text: { _0: draft.value, method:'type', submit:false } })
  draft.value = ''
}
function reset() {
  clearTimeout(fallback)
  clearTimeout(switchTimer)
  switchTimer = null
  setClicking(false)
  dialog.close('cancel')
  clearTimeout(reconnect)
  controls.disabled = true
  streamRequested = canControl = false
  mute()
  hideCamera()
  session = null
  candidates = []
  peer?.close()
  peer = null
  socket?.close()
  socket = null
  live.srcObject = null
  screen.removeAttribute('src')
  screen.hidden = live.hidden = true
}
function end(message) {
  ended = true
  byId('pair').hidden = byId('saved').hidden = true
  send({ bye: {} })
  reset()
  join.hidden = false
  join.textContent = 'Back to connection'
  join.onclick = () => location.replace('/')
  controls.hidden = true
  status(message)
}
byId('close').onclick = () => end('Session ended')
byId('stop').onclick = () => { mute(); inputEvent({ action: { _0: 'stopAgent' } }) }
document.addEventListener('visibilitychange', () => {
  if (document.hidden) { mute(); hideCamera() }
  else if (paired && !socket && !ended) connect()
})
window.addEventListener('pagehide', () => end('Session ended.'))

mic.onclick = async () => {
  if (audio) return mute()
  const turn = ++micTurn
  try {
    const ctx = audio = new AudioContext()
    mic.textContent = 'Cancel'
    await ctx.resume()
    await ctx.audioWorklet.addModule('/audio.js')
    if (turn !== micTurn) return
    const stream = await navigator.mediaDevices.getUserMedia({ audio: true })
    if (turn !== micTurn || document.hidden) return stopTracks(stream)
    input = stream
    const node = new AudioWorkletNode(ctx, 'pcm')
    let seq = 0
    node.port.onmessage = ({ data }) => {
      if (turn !== micTurn) return
      if (socket.bufferedAmount > 128 * 1024) { mute(); status('Audio paused · slow connection'); return }
      voice({ chunk: { seq: ++seq, pcm: base64(new Uint8Array(data)) } })
    }
    ctx.createMediaStreamSource(stream).connect(node).connect(ctx.destination)
    stream.getAudioTracks()[0].onended = () => { if (turn === micTurn) mute() }
    voice({ begin: { sampleRate: 16000 } })
    status('Phone mic on · waiting for Skydive')
    mic.textContent = 'Mute'
    mic.setAttribute('aria-pressed', 'true')
  } catch {
    if (turn === micTurn) { mute(); status('Check microphone access') }
  }
}

share.onclick = async () => {
  if (cameraStream || share.textContent === 'Cancel') return hideCamera()
  const turn = ++cameraTurn
  share.textContent = 'Cancel'
  try {
    const stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment' } })
    if (cameraTurn !== turn || document.hidden) return stopTracks(stream)
    camera.srcObject = cameraStream = stream
    camera.hidden = false
    await camera.play()
    if (cameraTurn !== turn) return
    share.setAttribute('aria-pressed', 'true')
    share.textContent = 'Hide camera'
    stream.getVideoTracks()[0].onended = () => { if (cameraTurn === turn) hideCamera() }
    const canvas = document.createElement('canvas')
    captureTimer = setInterval(() => {
      if (cameraPending || !camera.videoWidth || socket.bufferedAmount > 8192 || turn !== cameraTurn) return
      const scale = Math.min(1, (input ? 360 : 640) / Math.max(camera.videoWidth, camera.videoHeight))
      canvas.width = camera.videoWidth * scale
      canvas.height = camera.videoHeight * scale
      canvas.getContext('2d').drawImage(camera, 0, 0, canvas.width, canvas.height)
      const jpeg = canvas.toDataURL('image/jpeg', .52).split(',')[1]
      if (jpeg && jpeg.length < 160000) { cameraPending = true; send({ camera: { jpeg } }) }
    }, 300)
  } catch {
    if (turn === cameraTurn) { hideCamera(); status('Check camera access') }
  }
}

displays.onchange = () => {
  setClicking(false)
  displays.disabled = true
  status('Switching display…')
  send({ selectDisplay: { id: Number(displays.value) } })
  switchTimer = setTimeout(() => socket?.close(), 6500)
}
function ready() {
  clearTimeout(fallback)
  retries = 0
  if (controls.disabled) status(canControl ? 'Connected' : 'View only · allow Accessibility on Mac')
  controls.disabled = false
}
function useSnapshots() {
  if (snapshots || !session) return
  snapshots = true
  candidates = []
  peer?.close()
  peer = null
  live.hidden = true
  send({ startGlance: { _0: { displayId: selected, maxLongEdge: 1280, maxFramesPerSecond: 6, jpegQuality: .55, window: 1 } } })
}
async function offer(sdp) {
  if (snapshots) return
  const pc = peer = new RTCPeerConnection()
  pc.onicecandidate = ({ candidate: c }) => {
    if (peer === pc && c) send({ ice: { _0: { sdp: c.candidate, sdpMid: c.sdpMid, sdpMLineIndex: c.sdpMLineIndex } } })
  }
  pc.ondatachannel = ({ channel }) => {
    if (channel.label !== 'control' || peer !== pc) return channel.close()
    channel.onmessage = ({ data }) => {
      if (peer !== pc) return
      try { receive({ hostEvent: { _0: JSON.parse(data) } }) }
      catch { status('Could not read Mac status') }
    }
  }
  pc.ontrack = ({ track }) => {
    if (peer !== pc) return
    live.srcObject = new MediaStream([track])
    live.hidden = false
    live.onplaying = () => { if (peer === pc) ready() }
  }
  pc.onconnectionstatechange = () => {
    if (peer === pc && ['failed','disconnected'].includes(pc.connectionState)) useSnapshots()
  }
  try {
    await pc.setRemoteDescription({ type: 'offer', sdp })
    if (peer !== pc) return
    for (const candidate of candidates.splice(0)) await pc.addIceCandidate(candidate).catch(() => {})
    await pc.setLocalDescription(await pc.createAnswer())
    if (peer === pc) send({ answer: { _0: { kind: 'answer', sdp: pc.localDescription.sdp } } })
  } catch { if (peer === pc) useSnapshots() }
}
function receive(msg) {
  if (msg.cameraAck) cameraPending = false
  if (msg.bye) return end(msg.bye.reason || 'Mac ended the session.')
  if (msg.hostInfo) {
    const info = msg.hostInfo._0
    if (!info.supportsLiveSwitch || !info.supportsCamera) return end('Update C3 on the Mac.')
    if (!paired && remember.checked && handshake?.credential) {
      handshake.credential().then(key => trustedDevice('save', key)).then(() => {
        if (!ended) {
          byId('savedNotice').textContent = 'Device remembered'
          setTimeout(() => { byId('savedNotice').textContent = '' }, 4000)
        }
      }).catch(() => {
        if (!ended) byId('savedNotice').textContent = 'Could not save device. Pair again next visit.'
      })
    }
    paired = true
    canControl = info.permissions.accessibility
    touch.disabled = byId('type').disabled = working || !canControl
    byId('stop').disabled = !canControl
    if (!canControl) setClicking(false)
    if (!info.permissions.screenRecording) {
      if (streamRequested) return end('Screen access was removed on the Mac.')
      return status('Paired · waiting for Screen Recording on Mac')
    }
    if (streamRequested) {
      status(canControl ? 'Connected' : 'View only · allow Accessibility on Mac')
      return
    }
    streamRequested = true
    if (!info.displays.some(d => d.id === selected)) selected = info.displays.find(d => d.isMain)?.id
    displays.replaceChildren(...info.displays.map(d => new Option(d.name, d.id, false, d.id === selected)))
    displays.disabled = info.displays.length < 2
    status('Opening display…')
    snapshots = false
    send({ startStream: { _0: { displayId: selected, maxLongEdge: 1920, maxFramerate: 30, maxBitrateKbps: 5000 } } })
    fallback = setTimeout(useSnapshots, 5500)
  }
  if (msg.displaySelected) {
    clearTimeout(switchTimer)
    switchTimer = null
    selected = msg.displaySelected.id
    displays.disabled = false
    status('Connected')
  }
  if (msg.offer) void offer(msg.offer._0.sdp)
  if (msg.ice && !snapshots) {
    const c = msg.ice._0
    const candidate = { candidate: c.sdp, sdpMid: c.sdpMid, sdpMLineIndex: c.sdpMLineIndex }
    if (peer?.remoteDescription) peer.addIceCandidate(candidate).catch(() => {})
    else if (candidates.length < 128) candidates.push(candidate)
  }
  if (msg.frame && snapshots) {
    const current = socket
    screen.onload = () => {
      if (current !== socket) return
      ready()
      send({ frameAck: {} })
    }
    screen.onerror = () => { if (current === socket) socket.close() }
    screen.hidden = false
    screen.src = 'data:image/jpeg;base64,' + msg.frame._0.jpeg
  }
  const event = msg.hostEvent?._0
  if (event?.notice) status(event.notice._0)
  if (event?.skydive && streamRequested) {
    const state = event.skydive._0
    working = !!state.status?.startsWith('Working')
    touch.disabled = byId('type').disabled = working || !canControl
    if (working) setClicking(false)
    if (state.status) status(state.status)
    if (!input && state.buttons.includes('Unmute microphone')) status('Skydive mic muted')
    if (input && (state.status?.startsWith('Listening') || state.buttons.includes('Mute microphone')))
      status('Skydive is listening')
  }
  if (event?.voice) {
    const voiceState = event.voice._0
    mic.disabled = !voiceState.available
    if (input && (!voiceState.available || (!voiceState.active && voiceState.message))) mute()
    if (voiceState.message) status(voiceState.message)
  }
}
function connect() {
  if (socket || ended) return
  clearTimeout(reconnect)
  join.hidden = true
  status(paired ? 'Reconnecting…' : restored ? 'Connecting…' : 'Approve C3 Browser on the Mac')
  const state = handshake()
  const ws = socket = new WebSocket('wss://' + location.host + '/session')
  let lastResponse = Date.now()
  const heartbeat = setInterval(() => {
    if (socket !== ws || !session) return
    if (Date.now() - lastResponse > 20000) return ws.close()
    inputEvent({ ping: { sentAt: Date.now() } })
  }, 5000)
  ws.onmessage = async ({ data }) => {
    if (socket !== ws) return
    try {
      if (data === 'ready') return ws.send(JSON.stringify(state.hello))
      const wire = JSON.parse(data)
      if (session) {
        const msg = session.open(wire)
        lastResponse = Date.now()
        return receive(msg)
      }
      if (wire.rejected) return end(wire.rejected._0.message || 'Pairing declined. Reload and choose New code on the Mac.')
      const result = await state.authenticate(wire.challenge._0)
      if (socket !== ws || ws.readyState !== WebSocket.OPEN) return
      lastResponse = Date.now()
      session = result.session
      ws.send(JSON.stringify(result.auth))
    } catch { if (socket === ws) end('Verification failed. Reload and choose New code on the Mac.') }
  }
  ws.onclose = () => {
    clearInterval(heartbeat)
    if (socket !== ws) return
    reset()
    status('Disconnected')
    if (paired && retries++ < 5 && !document.hidden) reconnect = setTimeout(connect, 1000 * retries)
    else { join.hidden = false; join.textContent = 'Retry' }
  }
}
const pair = byId('pair'), code = byId('code')
const remember = byId('remember'), saved = byId('saved')
let restored = false
join.onclick = connect
function showPairing() {
  status('Select Safari on your Mac')
  pair.hidden = false
  controls.hidden = true
  try {
    handshake = device(params)
    code.hidden = code.disabled = true
    byId('codeLabel').hidden = true
    status('Ready to pair')
  } catch { handshake = null }
}
async function openDevice() {
  controls.hidden = true
  join.hidden = true
  try {
    const key = await trustedDevice('get')
    if (ended) return
    if (key) {
      handshake = rememberedDevice(key)
      restored = true
      saved.hidden = false
      status('Mac remembered')
      return
    }
  } catch {
    remember.disabled = true
    byId('savedNotice').textContent = 'Saved access unavailable in this browser'
  }
  if (!ended) showPairing()
}
byId('resume').onclick = () => {
  saved.hidden = true
  controls.hidden = false
  connect()
}
byId('forget').onclick = async () => {
  if (!window.confirm('Forget this Mac? Connecting again will require approval on the Mac.')) return
  byId('resume').disabled = true
  try {
    await trustedDevice('forget')
    location.replace('/')
  } catch {
    byId('resume').disabled = false
    status('Could not forget this Mac')
  }
}
openDevice()
pair.onsubmit = async event => {
  event.preventDefault()
  if (ended) return
  if (handshake) {
    pair.hidden = true
    controls.hidden = false
    return connect()
  }
  if (code.disabled || !/^[0-9]{8}$/.test(code.value)) return
  code.disabled = true
  const body = code.value
  code.value = ''
  try {
    const response = await fetch('/pair', {
      method: 'POST', headers: { 'Content-Type': 'text/plain' }, body, cache: 'no-store', redirect: 'error'
    })
    if (!response.ok) {
      status(response.status === 401 ? 'Incorrect code. Try again.' : 'Choose New code on the Mac.')
      return
    }
    const fragment = await response.text()
    if (ended) return
    handshake = device(new URLSearchParams(fragment))
    pair.hidden = true
    controls.hidden = false
    connect()
  } catch { status('Check Tailscale and choose New code on the Mac.') }
  finally { code.disabled = false }
}
