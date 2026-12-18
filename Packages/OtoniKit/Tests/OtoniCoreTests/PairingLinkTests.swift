import Foundation
import XCTest
@testable import OtoniCore

final class PairingLinkTests: XCTestCase {
    func testCurrentAndLegacyLinks() throws {
        let invite = PairingInvite(hostId: "mac", hostName: "Office Mac", hostPublicKey: Data(repeating: 7, count: 32),
                                   inviteId: "test", token: Data(repeating: 1, count: 32), port: 7420, addresses: ["192.168.1.2"])
        XCTAssertEqual(invite.url.scheme, "c3remote")
        XCTAssertEqual(PairingInvite(url: invite.url), invite)
        var link = try XCTUnwrap(URLComponents(url: invite.url, resolvingAgainstBaseURL: false))
        link.scheme = "otoni"
        XCTAssertEqual(PairingInvite(url: try XCTUnwrap(link.url)), invite)
        link.scheme = "https"
        XCTAssertNil(PairingInvite(url: try XCTUnwrap(link.url)))
    }

    func testSafariPairingUsesHTTPSWithSecretsOnlyInFragment() throws {
        let invite = PairingInvite(hostId: "mac", hostName: "Private name", hostPublicKey: Data(repeating: 255, count: 32),
                                   inviteId: "test", token: Data(repeating: 251, count: 32), port: 7420, addresses: ["192.168.1.2"])
        let origin = "https://mac.home.ts.net:8443"
        let url = try XCTUnwrap(invite.browserURL(origin: origin + "\n"))
        XCTAssertEqual(url.absoluteString.split(separator: "#").first, Substring(origin + "/"))
        XCTAssertNil(url.query)
        var parts = URLComponents()
        parts.percentEncodedQuery = url.fragment
        let fields = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(fields, ["v": "2", "id": "mac", "k": invite.hostPublicKey.base64URLEncoded,
                                "t": invite.token.base64URLEncoded, "i": "test"])
        for bad in ["", "http://mac.home.ts.net:8443", "https://mac.home.ts.net:443",
                    "https://mac.home.ts.net.evil.org:8443", origin + "/other", origin + "?q=x", origin + "#x"] {
            XCTAssertNil(invite.browserURL(origin: bad))
        }
    }
}
