import Foundation
import OtoniCore
import OtoniRTC
@preconcurrency import WebRTC

/// One WebRTC session: screen video out, control data channel in.
/// The host always creates the offer. Signaling goes through the encrypted `ClientSession`.
final class HostPeer: NSObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    private let pc: RTCPeerConnection
    private let videoSource: RTCVideoSource
    private let videoTrack: RTCVideoTrack
    private let capturer: ScreenCapturer
    private let control: RTCDataChannel
    private let injector: InputInjector
    private let request: StreamRequest
    private var closed = false
    private let lifecycle = NSLock()

    /// Outgoing signaling (offer, ICE). Called on the main queue.
    var onSignal: ((SessionMessage) -> Void)?
    var onConnectionState: ((RTCPeerConnectionState) -> Void)?

    init?(request: StreamRequest, injector: InputInjector) {
        let factory = RTCSupport.factory
        guard let pc = factory.peerConnection(with: RTCSupport.configuration(), constraints: RTCSupport.emptyConstraints, delegate: nil) else { return nil }
        self.pc = pc
        self.request = request
        self.injector = injector
        videoSource = factory.videoSource(forScreenCast: true)
        videoTrack = factory.videoTrack(with: videoSource, trackId: "screen")
        capturer = ScreenCapturer(repeatIdleFrames: true)
        let rtcCapturer = RTCVideoCapturer(delegate: videoSource)
        let source = videoSource
        capturer.onFrame = { buffer, ts in
            let frame = RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: buffer), rotation: ._0, timeStampNs: ts)
            source.capturer(rtcCapturer, didCapture: frame)
        }

        let dc = RTCDataChannelConfiguration()
        dc.isOrdered = true // input order matters (down before up)
        guard let control = pc.dataChannel(forLabel: OtoniConstants.controlChannelLabel, configuration: dc) else { return nil }
        self.control = control
        super.init()
        pc.delegate = self
        control.delegate = self

        let tInit = RTCRtpTransceiverInit()
        tInit.direction = .sendOnly
        tInit.streamIds = ["otoni"]
        if let t = pc.addTransceiver(with: videoTrack, init: tInit) {
            RTCSupport.preferH264(on: t)
        }
    }

    func start() async throws {
        let target = try await capturer.start(displayID: request.displayId, maxLongEdge: request.maxLongEdge, maxFramerate: request.maxFramerate)
        try lifecycle.withLock {
            guard !closed else { throw CancellationError() }
            injector.setTarget(bounds: target.boundsInPoints)
        }
        capturer.onStop = { [weak self] error in
            DispatchQueue.main.async { self?.onSignal?(.bye(reason: "Screen capture stopped: \(error?.localizedDescription ?? "unknown")")) }
        }

        let offer = try await withCheckedThrowingContinuation { (c: CheckedContinuation<RTCSessionDescription, Error>) in
            pc.offer(for: RTCSupport.emptyConstraints) { sdp, err in
                if let sdp { c.resume(returning: sdp) } else { c.resume(throwing: err ?? NSError(domain: "C3", code: 2)) }
            }
        }
        try await pc.setLocalDescription(offer)
        applyEncodingLimits()
        await MainActor.run { onSignal?(.offer(SessionDescription(offer))) }
    }

    func selectDisplay(_ id: UInt32) async throws {
        injector.reset()
        capturer.stop()
        try Task.checkCancellation()
        let target = try await capturer.start(displayID: id, maxLongEdge: request.maxLongEdge, maxFramerate: request.maxFramerate)
        try lifecycle.withLock {
            guard !closed, !Task.isCancelled else {
                capturer.stop()
                throw CancellationError()
            }
            injector.setTarget(bounds: target.boundsInPoints)
        }
    }

    func handle(_ message: SessionMessage) {
        switch message {
        case .answer(let d):
            pc.setRemoteDescription(d.rtc) { err in
                if let err { NSLog("C3: setRemoteDescription failed: \(err)") }
            }
        case .ice(let c):
            pc.add(c.rtc) { _ in }
        default:
            break
        }
    }

    func close() {
        guard lifecycle.withLock({
            if closed { return false }
            closed = true
            return true
        }) else { return }
        capturer.stop()
        injector.reset()
        control.close()
        pc.close()
    }

    /// Text on a screen stream must stay sharp: prefer dropping frames over dropping resolution.
    private func applyEncodingLimits() {
        guard let sender = pc.senders.first(where: { $0.track?.kind == kRTCMediaStreamTrackKindVideo }) else { return }
        let params = sender.parameters
        for e in params.encodings {
            e.maxBitrateBps = NSNumber(value: request.maxBitrateKbps * 1000)
            e.maxFramerate = NSNumber(value: request.maxFramerate)
        }
        params.degradationPreference = NSNumber(value: RTCDegradationPreference.maintainResolution.rawValue)
        sender.parameters = params
    }

    // MARK: RTCDataChannelDelegate

    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {}

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard let event = try? OtoniCoding.decode(InputEvent.self, from: buffer.data) else { return }
        if case .ping(let t) = event {
            dataChannel.sendJSON(HostEvent.pong(sentAt: t))
            return
        }
        lifecycle.withLock { if !closed { injector.handle(event) } }
    }

    func sendNotice(_ text: String) {
        control.sendJSON(HostEvent.notice(text))
    }

    @discardableResult
    func sendHostEvent(_ e: HostEvent) -> Bool {
        control.sendJSON(e)
    }

    // MARK: RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let c = IceCandidate(candidate)
        DispatchQueue.main.async { self.onSignal?(.ice(c)) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        DispatchQueue.main.async { self.onConnectionState?(newState) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
