// Downsample the browser's mono input to C3's 16 kHz signed PCM, in 40 ms packets.
class PCM extends AudioWorkletProcessor {
  phase = 0
  count = 0
  sum = 0
  position = 0
  packet = new Int16Array(640)
  process(inputs) {
    for (const sample of inputs[0]?.[0] ?? []) {
      this.sum += sample
      this.count++
      this.phase += 16000
      if (this.phase < sampleRate) continue
      this.phase -= sampleRate
      this.packet[this.position++] = Math.max(-1, Math.min(1, this.sum / this.count)) * 32767
      this.sum = this.count = 0
      if (this.position === this.packet.length) {
        this.port.postMessage(this.packet.buffer, [this.packet.buffer])
        this.packet = new Int16Array(640)
        this.position = 0
      }
    }
    return true
  }
}
registerProcessor('pcm', PCM)
