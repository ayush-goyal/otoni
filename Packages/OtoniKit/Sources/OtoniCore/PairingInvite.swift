import Foundation

/// What the Mac host encodes in its pairing QR code:
/// `c3remote://pair?v=2&id=…&n=…&k=…&i=…&t=…&p=7420&a=192.168.1.5,100.101.102.103,my-mac.tail1234.ts.net`
///
/// Scanning it with the iPhone Camera opens the C3 app via the URL scheme.
public struct PairingInvite: Equatable, Sendable {
    public var hostId: String
    public var hostName: String
    /// Host's X25519 public key (raw 32 bytes).
    public var hostPublicKey: Data
    public var inviteId: String
    /// One-time secret, never sent over the network by either side.
    public var token: Data
    public var port: UInt16
    /// Candidate addresses in preference order (LAN, Tailscale IP, MagicDNS name, Bonjour .local name).
    public var addresses: [String]
    /// Public `https://…trycloudflare.com` URL when remote access is on.
    public var tunnelURL: String?

    public init(hostId: String, hostName: String, hostPublicKey: Data, inviteId: String, token: Data, port: UInt16, addresses: [String], tunnelURL: String? = nil) {
        self.hostId = hostId
        self.hostName = hostName
        self.hostPublicKey = hostPublicKey
        self.inviteId = inviteId
        self.token = token
        self.port = port
        self.addresses = addresses
        self.tunnelURL = tunnelURL
    }

    public var url: URL {
        var c = URLComponents()
        c.scheme = OtoniConstants.urlScheme
        c.host = "pair"
        c.queryItems = [
            .init(name: "v", value: String(OtoniConstants.protocolVersion)),
            .init(name: "id", value: hostId),
            .init(name: "n", value: hostName),
            .init(name: "k", value: hostPublicKey.base64URLEncoded),
            .init(name: "i", value: inviteId),
            .init(name: "t", value: token.base64URLEncoded),
            .init(name: "p", value: String(port)),
            .init(name: "a", value: addresses.joined(separator: ",")),
        ] + (tunnelURL.map { [URLQueryItem(name: "u", value: $0)] } ?? [])
        return c.url!
    }

    /// The helper serves Safari at the root. Keep secrets out of HTTP requests and logs.
    public func browserURL(origin: String) -> URL? {
        guard var site = URLComponents(string: origin.trimmingCharacters(in: .whitespacesAndNewlines)),
              site.scheme == "https", site.port == 8443, let name = site.host,
              name.hasSuffix(".ts.net"), name.range(of: #"^[a-zA-Z0-9.-]+$"#, options: .regularExpression) != nil,
              site.user == nil, site.password == nil, site.path.isEmpty || site.path == "/",
              site.query == nil, site.fragment == nil else { return nil }
        var fields = URLComponents()
        fields.queryItems = [
            .init(name: "v", value: String(OtoniConstants.protocolVersion)),
            .init(name: "id", value: hostId),
            .init(name: "k", value: hostPublicKey.base64URLEncoded),
            .init(name: "i", value: inviteId),
            .init(name: "t", value: token.base64URLEncoded)
        ]
        site.path = "/"
        site.percentEncodedFragment = fields.percentEncodedQuery
        return site.url
    }

    public init?(url: URL) {
        guard url.scheme == OtoniConstants.urlScheme || url.scheme == "otoni", url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        func q(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let id = q("id"), let name = q("n"),
              let k = q("k").flatMap(Data.init(base64URLEncoded:)), k.count == 32,
              let inviteId = q("i"),
              let t = q("t").flatMap(Data.init(base64URLEncoded:)), t.count >= 16,
              let port = q("p").flatMap(UInt16.init)
        else { return nil }
        let addresses = (q("a") ?? "").split(separator: ",").map(String.init).filter { !$0.isEmpty }
        self.init(hostId: id, hostName: name, hostPublicKey: k, inviteId: inviteId, token: t, port: port, addresses: addresses, tunnelURL: q("u"))
    }
}

public extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLEncoded s: String) {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        self.init(base64Encoded: b)
    }
}
