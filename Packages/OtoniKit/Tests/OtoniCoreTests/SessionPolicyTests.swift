import XCTest
import OtoniCore

final class SessionPolicyTests: XCTestCase {
    func testSpeechDuringSettleStaysInOrder() {
        var audio = VoicePreroll()
        let id = audio.begin()
        for i in 0..<100 { XCTAssertTrue(audio.hold(Data([UInt8(i)]))) }
        XCTAssertEqual(audio.drain(id), (0..<100).map { Data([UInt8($0)]) })
        XCTAssertFalse(audio.hold(Data([100])))
        XCTAssertTrue(audio.drain(id).isEmpty)
    }

    func testStaleDrainAndByteLimit() {
        var audio = VoicePreroll()
        let old = audio.begin()
        XCTAssertTrue(audio.hold(Data([0])))
        audio.cancel()
        let current = audio.begin()
        XCTAssertTrue(audio.hold(Data([1])))
        let full = Data(repeating: 2, count: 800_000)
        XCTAssertTrue(audio.hold(full))
        XCTAssertTrue(audio.drain(old).isEmpty)
        XCTAssertEqual(audio.drain(current), [full])
    }

    func testBoundedRecoveryAndFallback() {
        var policy = SessionPolicy()
        XCTAssertEqual((0..<6).compactMap { _ in policy.retryDelay() }, [0.15, 0.4, 0.9, 1.8, 3.6])
        policy.recovered()
        XCTAssertEqual(policy.retryDelay(), 0.15)
        XCTAssertEqual(SessionPolicy.fallbackDelay(remote: false, hasOffer: false, connected: false), 0.7)
        XCTAssertEqual(SessionPolicy.fallbackDelay(remote: true, hasOffer: true, connected: false), 0.7)
        XCTAssertGreaterThan(SessionPolicy.fallbackDelay(remote: false, hasOffer: true, connected: false), 0.7)
    }

    func testMotionCoalescesAndFlushesAtEdges() {
        var batch = MotionBatch()
        for i in 0..<1000 { XCTAssertTrue(batch.append(.pointerMove(x: Double(i)/1000, y: 0)).isEmpty) }
        XCTAssertTrue(batch.append(.scroll(dx: 1, dy: 4)).isEmpty)
        XCTAssertTrue(batch.append(.scroll(dx: 3, dy: -2)).isEmpty)
        let click = InputEvent.pointerButton(button: .left, down: true, x: 1, y: 0)
        XCTAssertEqual(batch.append(click), [.pointerMove(x: 0.999, y: 0), .scroll(dx: 4, dy: 2), click])
        XCTAssertTrue(batch.flush().isEmpty)
    }

    func testPacingBacksOffAndRecoversWithinLimits() {
        var pacing = RelayPacing(kbps: 2500, window: 6)
        for _ in 0..<30 { pacing.observe(milliseconds: 40, fps: 30) }
        XCTAssertEqual(pacing.window, 3)
        for _ in 0..<300 { pacing.observe(milliseconds: 210, fps: 30) }
        XCTAssertEqual(pacing.kbps, 600)
        for _ in 0..<600 { pacing.observe(milliseconds: 40, fps: 30) }
        XCTAssertEqual(pacing.kbps, 2500)
    }
}

extension SessionPolicyTests {
    func testOldAndNewMediaRequestsAreCompatible() throws {
        let old = Data(#"{"maxLongEdge":1600,"maxFramesPerSecond":4,"jpegQuality":0.5}"#.utf8)
        let decoded = try JSONDecoder().decode(GlanceRequest.self, from: old)
        XCTAssertNil(decoded.adaptive)
        XCTAssertNil(decoded.displayId)
        var request = GlanceRequest.socketVideo
        request.adaptive = true
        request.displayId = 42
        let data = try JSONEncoder().encode(request)
        XCTAssertEqual(try JSONDecoder().decode(GlanceRequest.self, from: data), request)
        struct LegacyRequest: Decodable {
            let maxLongEdge: Int
            let window: Int
        }
        let legacy = try JSONDecoder().decode(LegacyRequest.self, from: data)
        XCTAssertEqual(legacy.maxLongEdge, 1600)
        XCTAssertEqual(legacy.window, 6)
    }
}

extension SessionPolicyTests {
    func testScreenTestSurvivesPollingButNotFailureOrRelaunch() {
        let check = ScreenAccessCheck()
        XCTAssertFalse(check.allowed(preflight: false))
        check.recordCapture(success: true)
        for _ in 0..<5 { XCTAssertTrue(check.allowed(preflight: false)) }
        XCTAssertFalse(ScreenAccessCheck().allowed(preflight: false))
        check.recordCapture(success: false)
        XCTAssertFalse(check.allowed(preflight: false))
    }

    func testScreenRevocationAfterPreflightCatchesUp() {
        let check = ScreenAccessCheck()
        check.recordCapture(success: true)
        XCTAssertTrue(check.allowed(preflight: true))
        XCTAssertFalse(check.allowed(preflight: false))
    }
}
