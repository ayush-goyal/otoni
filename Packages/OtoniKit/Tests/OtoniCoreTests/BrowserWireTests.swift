import Foundation
import XCTest
@testable import OtoniCore

final class BrowserWireTests: XCTestCase {
    func testBrowserMessagesDecodeWithSwiftCodable() throws {
        let examples: [(String, SessionMessage)] = [
            (#"{"camera":{}}"#, .camera(jpeg: nil)),
            (#"{"camera":{"jpeg":"AQI="}}"#, .camera(jpeg: Data([1, 2]))),
            (#"{"selectDisplay":{"id":7}}"#, .selectDisplay(id: 7)),
            (#"{"input":{"_0":{"voice":{"_0":{"begin":{"sampleRate":16000}}}}}}"#, .input(.voice(.begin(sampleRate: 16000)))),
            (#"{"input":{"_0":{"text":{"_0":"draft","method":"type","submit":false}}}}"#, .input(.text("draft", method: .type, submit: false))),
            (#"{"input":{"_0":{"action":{"_0":"stopAgent"}}}}"#, .input(.action(.stopAgent))),
            (#"{"startGlance":{"_0":{"maxLongEdge":1280,"maxFramesPerSecond":6,"jpegQuality":0.55,"window":1}}}"#,
             .startGlance(GlanceRequest(maxLongEdge: 1280, maxFramesPerSecond: 6, jpegQuality: 0.55, window: 1)))
        ]
        for (json, message) in examples {
            XCTAssertEqual(try OtoniCoding.decode(SessionMessage.self, from: Data(json.utf8)), message)
        }
    }

    func testHostResponseShapes() throws {
        XCTAssertEqual(String(decoding: try OtoniCoding.encode(SessionMessage.cameraAck), as: UTF8.self), #"{"cameraAck":{}}"#)
        XCTAssertEqual(String(decoding: try OtoniCoding.encode(SessionMessage.displaySelected(id: 7)), as: UTF8.self),
                       #"{"displaySelected":{"id":7}}"#)
        XCTAssertEqual(String(decoding: try OtoniCoding.encode(WireMessage.sealed(.init(seq: 1, box: Data([1])))), as: UTF8.self),
                       #"{"sealed":{"_0":{"box":"AQ==","seq":1}}}"#)
    }
}
