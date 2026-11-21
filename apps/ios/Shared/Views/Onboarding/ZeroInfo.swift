import SwiftUI
import CFNetwork
import CryptoKit
import Security
import Zero

private enum Argon2idPow {
    private static let blake2bIV: [UInt64] = [
        0x6a09e667f3bcc908, 0xbb67ae8584caa73b,
        0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
        0x510e527fade682d1, 0x9b05688c2b3e6c1f,
        0x1f83d9abfb41bd6b, 0x5be0cd19137e2179
    ]

    private static let sigma: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
        [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
        [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0],
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3]
    ]

    @inline(__always)
    private static func rotr64(_ x: UInt64, _ n: UInt64) -> UInt64 {
        (x >> n) | (x << (64 - n))
    }

    private static func load64LE(_ b: [UInt8], _ off: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<8 {
            v |= UInt64(b[off + i]) << (8 * i)
        }
        return v
    }

    private static func appendLE32(_ dst: inout [UInt8], _ v: UInt32) {
        dst.append(UInt8(v & 0xFF))
        dst.append(UInt8((v >> 8) & 0xFF))
        dst.append(UInt8((v >> 16) & 0xFF))
        dst.append(UInt8((v >> 24) & 0xFF))
    }

    static func blake2b(_ input: [UInt8], outLen: Int) -> [UInt8] {
        var h = blake2bIV
        h[0] ^= (0x01010000 | UInt64(outLen))

        var m = [UInt64](repeating: 0, count: 16)
        var v = [UInt64](repeating: 0, count: 16)
        var block = [UInt8](repeating: 0, count: 128)
        var offset = 0
        var compressed: UInt64 = 0

        func compress(last: Bool) {
            for i in 0..<16 { m[i] = load64LE(block, i * 8) }
            for i in 0..<8 {
                v[i] = h[i]
                v[i + 8] = blake2bIV[i]
            }
            v[12] ^= compressed
            if last { v[14] = ~v[14] }

            func gB(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt64, _ y: UInt64) {
                v[a] = v[a] &+ v[b] &+ x
                v[d] = rotr64(v[d] ^ v[a], 32)
                v[c] = v[c] &+ v[d]
                v[b] = rotr64(v[b] ^ v[c], 24)
                v[a] = v[a] &+ v[b] &+ y
                v[d] = rotr64(v[d] ^ v[a], 16)
                v[c] = v[c] &+ v[d]
                v[b] = rotr64(v[b] ^ v[c], 63)
            }

            for r in 0..<12 {
                let s = sigma[r]
                gB(0, 4, 8, 12, m[s[0]], m[s[1]])
                gB(1, 5, 9, 13, m[s[2]], m[s[3]])
                gB(2, 6, 10, 14, m[s[4]], m[s[5]])
                gB(3, 7, 11, 15, m[s[6]], m[s[7]])
                gB(0, 5, 10, 15, m[s[8]], m[s[9]])
                gB(1, 6, 11, 12, m[s[10]], m[s[11]])
                gB(2, 7, 8, 13, m[s[12]], m[s[13]])
                gB(3, 4, 9, 14, m[s[14]], m[s[15]])
            }
            for i in 0..<8 { h[i] ^= v[i] ^ v[i + 8] }
        }

        let total = input.count
        if total == 0 {
            compress(last: true)
        } else {
            while offset + 128 < total {
                block.replaceSubrange(0..<128, with: input[offset..<(offset + 128)])
                compressed &+= 128
                compress(last: false)
                offset += 128
            }
            let rem = total - offset
            block = [UInt8](repeating: 0, count: 128)
            block.replaceSubrange(0..<rem, with: input[offset..<total])
            compressed &+= UInt64(rem)
            compress(last: true)
        }

        var out = [UInt8](repeating: 0, count: outLen)
        for i in 0..<outLen {
            out[i] = UInt8((h[i / 8] >> (8 * (i % 8))) & 0xFF)
        }
        return out
    }

    private static func blake2bLong(_ outLen: Int, _ data: [UInt8]) -> [UInt8] {
        var prefixed: [UInt8] = []
        prefixed.reserveCapacity(4 + data.count)
        appendLE32(&prefixed, UInt32(outLen))
        prefixed.append(contentsOf: data)
        if outLen <= 64 { return blake2b(prefixed, outLen: outLen) }

        var out = [UInt8]()
        out.reserveCapacity(outLen)
        var v = blake2b(prefixed, outLen: 64)
        out.append(contentsOf: v[0..<32])
        var rem = outLen - 32
        while rem > 64 {
            v = blake2b(v, outLen: 64)
            out.append(contentsOf: v[0..<32])
            rem -= 32
        }
        out.append(contentsOf: blake2b(v, outLen: rem))
        return out
    }

    @inline(__always)
    private static func gArgon(_ z: inout [UInt64], _ a: Int, _ b: Int, _ c: Int, _ d: Int) {
        var va = z[a], vb = z[b], vc = z[c], vd = z[d]
        va = va &+ vb &+ 2 &* (va & 0xFFFFFFFF) &* (vb & 0xFFFFFFFF)
        vd = rotr64(vd ^ va, 32)
        vc = vc &+ vd &+ 2 &* (vc & 0xFFFFFFFF) &* (vd & 0xFFFFFFFF)
        vb = rotr64(vb ^ vc, 24)
        va = va &+ vb &+ 2 &* (va & 0xFFFFFFFF) &* (vb & 0xFFFFFFFF)
        vd = rotr64(vd ^ va, 16)
        vc = vc &+ vd &+ 2 &* (vc & 0xFFFFFFFF) &* (vd & 0xFFFFFFFF)
        vb = rotr64(vb ^ vc, 63)
        z[a] = va; z[b] = vb; z[c] = vc; z[d] = vd
    }

    private static func pStep(_ z: inout [UInt64], _ idx: [Int]) {
        gArgon(&z, idx[0], idx[4], idx[8], idx[12])
        gArgon(&z, idx[1], idx[5], idx[9], idx[13])
        gArgon(&z, idx[2], idx[6], idx[10], idx[14])
        gArgon(&z, idx[3], idx[7], idx[11], idx[15])
        gArgon(&z, idx[0], idx[5], idx[10], idx[15])
        gArgon(&z, idx[1], idx[6], idx[11], idx[12])
        gArgon(&z, idx[2], idx[7], idx[8], idx[13])
        gArgon(&z, idx[3], idx[4], idx[9], idx[14])
    }

    private static func compressBlocks(_ x: [UInt64], _ y: [UInt64]) -> [UInt64] {
        var r = [UInt64](repeating: 0, count: 128)
        var z = [UInt64](repeating: 0, count: 128)
        for i in 0..<128 {
            let v = x[i] ^ y[i]
            r[i] = v
            z[i] = v
        }
        for i in 0..<8 {
            let b = 16 * i
            pStep(&z, Array(b..<(b + 16)))
        }
        for i in 0..<8 {
            let c = 2 * i
            pStep(&z, [
                c, c + 1, 16 + c, 16 + c + 1, 32 + c, 32 + c + 1, 48 + c, 48 + c + 1,
                64 + c, 64 + c + 1, 80 + c, 80 + c + 1, 96 + c, 96 + c + 1, 112 + c, 112 + c + 1
            ])
        }
        var out = [UInt64](repeating: 0, count: 128)
        for i in 0..<128 { out[i] = r[i] ^ z[i] }
        return out
    }

    private static func bytesToBlock(_ b: [UInt8]) -> [UInt64] {
        var block = [UInt64](repeating: 0, count: 128)
        for i in 0..<128 { block[i] = load64LE(b, i * 8) }
        return block
    }

    static func hash(secret: [UInt8], salt: [UInt8], memoryCost: Int = 8192, timeCost: Int = 1, outLen: Int = 32) -> [UInt8] {
        var h0In: [UInt8] = []
        appendLE32(&h0In, 1)
        appendLE32(&h0In, UInt32(outLen))
        appendLE32(&h0In, UInt32(memoryCost))
        appendLE32(&h0In, UInt32(timeCost))
        appendLE32(&h0In, 0x13)
        appendLE32(&h0In, 2)
        appendLE32(&h0In, UInt32(secret.count))
        h0In.append(contentsOf: secret)
        appendLE32(&h0In, UInt32(salt.count))
        h0In.append(contentsOf: salt)
        appendLE32(&h0In, 0)
        appendLE32(&h0In, 0)

        let h0 = blake2b(h0In, outLen: 64)
        var blocks = [[UInt64]](repeating: [], count: memoryCost)
        var seed0 = h0
        appendLE32(&seed0, 0)
        appendLE32(&seed0, 0)
        blocks[0] = bytesToBlock(blake2bLong(1024, seed0))

        var seed1 = h0
        appendLE32(&seed1, 1)
        appendLE32(&seed1, 0)
        blocks[1] = bytesToBlock(blake2bLong(1024, seed1))

        let sl = memoryCost / 4
        let zeroBlock = [UInt64](repeating: 0, count: 128)
        var addrInput = [UInt64](repeating: 0, count: 128)
        var addrBlock = zeroBlock
        var prevSlice = -1
        var addrCounter: UInt64 = 0

        for i in 2..<memoryCost {
            let slice = i / sl
            let idxInSlice = i % sl
            let j1: UInt64
            if slice < 2 {
                if slice != prevSlice {
                    prevSlice = slice
                    addrCounter = 0
                }
                if idxInSlice % 128 == 0 || i == 2 {
                    addrCounter += 1
                    addrInput = [UInt64](repeating: 0, count: 128)
                    addrInput[2] = UInt64(slice)
                    addrInput[3] = UInt64(memoryCost)
                    addrInput[4] = UInt64(timeCost)
                    addrInput[5] = 2
                    addrInput[6] = addrCounter
                    let tmp = compressBlocks(zeroBlock, addrInput)
                    addrBlock = compressBlocks(zeroBlock, tmp)
                }
                j1 = addrBlock[idxInSlice % 128] & 0xFFFFFFFF
            } else {
                j1 = blocks[i - 1][0] & 0xFFFFFFFF
            }

            let refArea = UInt64(i - 1)
            var rel = (j1 &* j1) >> 32
            rel = refArea - 1 - ((refArea &* rel) >> 32)
            blocks[i] = compressBlocks(blocks[i - 1], blocks[Int(rel)])
        }

        var lastBytes = [UInt8]()
        lastBytes.reserveCapacity(1024)
        for w in blocks[memoryCost - 1] {
            for shift in 0..<8 {
                lastBytes.append(UInt8((w >> (8 * shift)) & 0xFF))
            }
        }
        return blake2bLong(outLen, lastBytes)
    }
}

struct ZeroPhraseIdentity {
    let phrase: String
    let deepLink: String
    let slug: String
}

private final class BrokerPinningDelegate: NSObject, URLSessionDelegate {
    fileprivate static let simplBrokerHosts: Set<String> = [
        "zeroapi.simpl.global",
        "zeroeu.simpl.global",
        "zerona.simpl.global"
    ]
    private static let pinnedCaCertSha256: Set<String> = [
        "7l96vWmBuwJVYyzY9JKDRRtLGIRNEgQLRO4A8HuP4sY=",
        "D8CQHMorrp6f27AtUNAvEJT3s2ZyCGmRueiXYm3EhfA=",
        "ojctBkMelxY2Xu7UfsAgNRSX0YL8wDjkV+WBaKA8rAc=",
        "l2WN6MaN+pis4eUCimPVShqukRs+IUcQdsaFDNCMurQ="
    ]

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let serverTrust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        guard SecTrustEvaluateWithError(serverTrust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let host = challenge.protectionSpace.host.lowercased()
        guard Self.simplBrokerHosts.contains(host) else {
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
            return
        }
        guard let chain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate] else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let matched = chain.contains { cert in
            let der = SecCertificateCopyData(cert) as Data
            let digest = Data(SHA256.hash(data: der)).base64EncodedString()
            return Self.pinnedCaCertSha256.contains(digest)
        }
        if matched {
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

enum ZeroDiscoveryMode: String, CaseIterable, Identifiable {
    case simplNetwork = "simpl_network"
    case selfHosted   = "self_hosted"
    case airGapped    = "air_gapped"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .simplNetwork: return "Simpl Network (Default)"
        case .selfHosted:   return "Self-Hosted Broker"
        case .airGapped:    return "Air-Gapped / Direct Only"
        }
    }

    var subtitle: String {
        switch self {
        case .simplNetwork:
            return "Encrypted rendezvous via pinned zeroapi/zeroeu/zerona.simpl.global cluster with SPKI verification."
        case .selfHosted:
            return "Discovery routes exclusively through your custom HTTPS endpoint with zero fallback to Simpl servers."
        case .airGapped:
            return "Disables all broker network lookups. Exchange contacts via direct QR code or 1-time links only."
        }
    }
}

final class ZeroIdentityBridge {
    static let shared = ZeroIdentityBridge()

    private let simplBrokerHosts: Set<String> = [
        "zeroapi.simpl.global",
        "zeroeu.simpl.global",
        "zerona.simpl.global"
    ]
    private let directoryUrls = [
        "https://zeroapi.simpl.global",
        "https://zeroeu.simpl.global",
        "https://zerona.simpl.global"
    ]
    static let deepLinkPrefix = "https://simpl.global/add/"
    private let argon2Salt = Array("zero-argon2id-pow".utf8)
    private let maxIterations: UInt64 = 100_000
    private let maskedUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"
    private let directoryUrlKey = "app.zero.directory_url"
    private let discoveryModeKey = "app.zero.discovery_mode"
    private let customBrokerUrlKey = "app.zero.custom_broker_url"
    private let phraseDefaultsKey = "app.zero.account.phrase"
    private let deepLinkDefaultsKey = "app.zero.account.deeplink"
    private let cacheDefaultsKey = "app.zero.account.identity_cache"

    var discoveryMode: ZeroDiscoveryMode {
        get {
            if let raw = UserDefaults.standard.string(forKey: discoveryModeKey),
               let mode = ZeroDiscoveryMode(rawValue: raw) {
                return mode
            }
            if let legacy = UserDefaults.standard.string(forKey: directoryUrlKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                if legacy == "off" || legacy == "disabled" || legacy == "none" || legacy == "air_gapped" || legacy == "direct_only" {
                    return .airGapped
                }
                if legacy.hasPrefix("https://") {
                    if let url = URL(string: legacy), let host = url.host?.lowercased(), BrokerPinningDelegate.simplBrokerHosts.contains(host) {
                        return .simplNetwork
                    }
                    return .selfHosted
                }
            }
            return .simplNetwork
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: discoveryModeKey)
            switch newValue {
            case .simplNetwork:
                UserDefaults.standard.removeObject(forKey: directoryUrlKey)
            case .selfHosted:
                if let url = customBrokerUrl {
                    UserDefaults.standard.set(url, forKey: directoryUrlKey)
                }
            case .airGapped:
                UserDefaults.standard.set("air_gapped", forKey: directoryUrlKey)
            }
        }
    }

    var customBrokerUrl: String? {
        get {
            let custom = UserDefaults.standard.string(forKey: customBrokerUrlKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let custom = custom, !custom.isEmpty {
                return custom
            }
            let legacy = UserDefaults.standard.string(forKey: directoryUrlKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let legacy = legacy, legacy.lowercased().hasPrefix("https://") {
                return legacy
            }
            return nil
        }
        set {
            if let val = newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty {
                UserDefaults.standard.set(val, forKey: customBrokerUrlKey)
                if discoveryMode == .selfHosted {
                    UserDefaults.standard.set(val, forKey: directoryUrlKey)
                }
            } else {
                UserDefaults.standard.removeObject(forKey: customBrokerUrlKey)
            }
        }
    }

    var currentPhrase: String? {
        get { UserDefaults.standard.string(forKey: phraseDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: phraseDefaultsKey) }
    }

    var hasActiveProxy: Bool {
        if let raw = groupDefaults.string(forKey: GROUP_DEFAULT_NETWORK_SOCKS_PROXY)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return true
        }
        return false
    }

    var currentDeepLink: String? {
        get { UserDefaults.standard.string(forKey: deepLinkDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: deepLinkDefaultsKey) }
    }

    static func normalizePhrase(_ raw: String) -> String {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split { $0.isWhitespace || $0 == "-" }
            .map { $0.lowercased().capitalized }
        guard parts.count == 4, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isLetter) }) else {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return parts.joined(separator: "-")
    }

    static func isValid4WordPhrase(_ raw: String) -> Bool {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split { $0.isWhitespace || $0 == "-" }
        return parts.count == 4 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isLetter) }
    }

    static func extractResolveTarget(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix(deepLinkPrefix) {
            return String(trimmed.dropFirst(deepLinkPrefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        let digits = trimmed.filter(\.isNumber)
        if digits.count == 6 {
            let d = Array(digits)
            return String(d[0..<3]) + "-" + String(d[3..<6])
        }
        if isValid4WordPhrase(trimmed) {
            return trimmed.split { $0.isWhitespace || $0 == "-" }.map { $0.lowercased() }.joined(separator: "-")
        }
        return trimmed
    }

    private func parseSocksProxy(_ raw: String) -> (host: String, port: Int, user: String?, pass: String?) {
        var remaining = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var user: String? = nil
        var pass: String? = nil
        if let atIdx = remaining.lastIndex(of: "@") {
            let creds = String(remaining[..<atIdx])
            remaining = String(remaining[remaining.index(after: atIdx)...])
            if let colonIdx = creds.firstIndex(of: ":") {
                user = String(creds[..<colonIdx])
                pass = String(creds[creds.index(after: colonIdx)...])
            } else if !creds.isEmpty {
                user = creds
            }
        }
        var host = "127.0.0.1"
        var port = 9050
        if remaining.hasPrefix("["), let closeIdx = remaining.firstIndex(of: "]") {
            let inside = String(remaining[remaining.index(after: remaining.startIndex)..<closeIdx])
            if !inside.isEmpty { host = inside }
            let tail = remaining[remaining.index(after: closeIdx)...]
            if tail.hasPrefix(":"), let parsed = Int(tail.dropFirst()) { port = parsed }
        } else if let colonIdx = remaining.lastIndex(of: ":") {
            let h = String(remaining[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            if !h.isEmpty { host = h }
            if let parsed = Int(remaining[remaining.index(after: colonIdx)...]) { port = parsed }
        } else if !remaining.isEmpty {
            host = remaining
        }
        if host.lowercased() == "localhost" || host.isEmpty {
            host = "127.0.0.1"
        }
        return (host, port, user, pass)
    }

    private func candidateDirectoryUrls() -> [String] {
        switch discoveryMode {
        case .airGapped:
            // Air-gapped / Direct P2P mode: never make any network discovery requests
            return []
        case .selfHosted:
            guard let custom = customBrokerUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
                  custom.lowercased().hasPrefix("https://"),
                  let parsed = URL(string: custom),
                  let host = parsed.host?.lowercased(),
                  !host.isEmpty,
                  !simplBrokerHosts.contains(host) else {
                // If custom broker URL is invalid or pointing to Simpl, fail closed with zero silent fallback
                return []
            }
            return [custom.trimmingCharacters(in: CharacterSet(charactersIn: "/"))]
        case .simplNetwork:
            return directoryUrls
        }
    }

    private func performRequest(_ req: URLRequest) async throws -> (Data, URLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        if let rawProxy = groupDefaults.string(forKey: GROUP_DEFAULT_NETWORK_SOCKS_PROXY)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !rawProxy.isEmpty {
            _ = await TorManager.shared.ensureStarted()
            let parsed = parseSocksProxy(rawProxy)
            guard (1...65535).contains(parsed.port) else {
                throw NSError(domain: "ZeroIdentityBridge", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid SOCKS5 proxy port"])
            }
            var proxyDict: [AnyHashable: Any] = [
                kCFStreamPropertySOCKSProxyHost as String: parsed.host,
                kCFStreamPropertySOCKSProxyPort as String: parsed.port,
                kCFStreamPropertySOCKSVersion as String: kCFStreamSocketSOCKSVersion5 as String,
                "SOCKSEnable": 1,
                "SOCKSProxy": parsed.host,
                "SOCKSPort": parsed.port
            ]
            if let user = parsed.user, !user.isEmpty {
                proxyDict[kCFStreamPropertySOCKSUser as String] = user
                proxyDict[kCFStreamPropertySOCKSPassword as String] = parsed.pass ?? ""
            }
            config.connectionProxyDictionary = proxyDict
        }
        var securedReq = req
        securedReq.httpShouldHandleCookies = false
        let session = URLSession(configuration: config, delegate: BrokerPinningDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: securedReq)
    }

    func solveArgon2idPuzzle(inviteUrl: String, time: Int64) async throws -> String {
        try await Task.detached(priority: .userInitiated) { [argon2Salt, maxIterations] in
            var nonce: UInt64 = 0
            while nonce < maxIterations {
                try Task.checkCancellation()
                let secret = Array("\(inviteUrl):\(time):\(nonce)".utf8)
                let digest = Argon2idPow.hash(secret: secret, salt: argon2Salt)
                if digest[0] == 0 && (digest[1] & 0xC0) == 0 {
                    return String(nonce)
                }
                nonce += 1
            }
            throw NSError(domain: "ZeroIdentityBridge", code: 408, userInfo: [NSLocalizedDescriptionKey: "Argon2id PoW solver timeout"])
        }.value
    }

    func provisionPhraseAndDeepLink(localCryptoInviteUrl: String) async throws -> ZeroPhraseIdentity {
        let effectiveInvite = localCryptoInviteUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !effectiveInvite.isEmpty else {
            throw NSError(domain: "ZeroIdentityBridge", code: 400, userInfo: [NSLocalizedDescriptionKey: "Missing local invite URI"])
        }
        let timestamp = Int64(Date().timeIntervalSince1970)
        let verifiedNonce = try await solveArgon2idPuzzle(inviteUrl: effectiveInvite, time: timestamp)

        let bodyData = try JSONSerialization.data(withJSONObject: [
            "invite_url": effectiveInvite,
            "nonce": verifiedNonce,
            "timestamp": timestamp
        ])

        let candidates = candidateDirectoryUrls()
        guard !candidates.isEmpty else {
            throw NSError(domain: "ZeroIdentityBridge", code: 503, userInfo: [NSLocalizedDescriptionKey: "Contact discovery broker is disabled. Share a direct QR or 1-time link."])
        }
        let reqTimeout: TimeInterval = hasActiveProxy ? 25.0 : 10.0
        let attempts = hasActiveProxy ? 2 : 1
        for attempt in 0..<attempts {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
            for base in candidates {
                guard let url = URL(string: "\(base)/api/v1/identity/phrase") else { continue }
                var req = URLRequest(url: url, timeoutInterval: reqTimeout)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(maskedUserAgent, forHTTPHeaderField: "User-Agent")
                req.httpBody = bodyData
                do {
                    let (data, resp) = try await performRequest(req)
                    if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                       let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let phrase = json["phrase"] as? String,
                       let deepLink = json["deep_link"] as? String,
                       let slug = json["slug"] as? String {
                        let normalized = Self.normalizePhrase(phrase)
                        cacheIdentityMapping(key: normalized, inviteUrl: effectiveInvite)
                        currentPhrase = normalized
                        currentDeepLink = deepLink
                        return ZeroPhraseIdentity(phrase: normalized, deepLink: deepLink, slug: slug)
                    }
                } catch {
                    continue
                }
            }
        }

        throw NSError(domain: "ZeroIdentityBridge", code: 503, userInfo: [NSLocalizedDescriptionKey: "Couldn't reach the Zero rendezvous service yet. Try again or continue with direct links."])
    }

    func provisionEphemeral6DigitCode(localCryptoInviteUrl: String) async throws -> String {
        let effectiveInvite = localCryptoInviteUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !effectiveInvite.isEmpty else {
            throw NSError(domain: "ZeroIdentityBridge", code: 400, userInfo: [NSLocalizedDescriptionKey: "Missing local invite URI"])
        }
        let timestamp = Int64(Date().timeIntervalSince1970)
        let verifiedNonce = try await solveArgon2idPuzzle(inviteUrl: effectiveInvite, time: timestamp)

        let bodyData = try JSONSerialization.data(withJSONObject: [
            "invite_url": effectiveInvite,
            "nonce": verifiedNonce,
            "timestamp": timestamp
        ])

        let candidates = candidateDirectoryUrls()
        guard !candidates.isEmpty else {
            throw NSError(domain: "ZeroIdentityBridge", code: 503, userInfo: [NSLocalizedDescriptionKey: "Contact discovery broker is disabled. Share a direct QR or 1-time link."])
        }
        let reqTimeout: TimeInterval = hasActiveProxy ? 25.0 : 10.0
        let attempts = hasActiveProxy ? 2 : 1
        for attempt in 0..<attempts {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
            for base in candidates {
                guard let url = URL(string: "\(base)/api/v1/identity/ephemeral") else { continue }
                var req = URLRequest(url: url, timeoutInterval: reqTimeout)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(maskedUserAgent, forHTTPHeaderField: "User-Agent")
                req.httpBody = bodyData
                do {
                    let (data, resp) = try await performRequest(req)
                    if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                       let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let code = json["code"] as? String {
                        cacheIdentityMapping(key: code, inviteUrl: effectiveInvite)
                        return code
                    }
                } catch {
                    continue
                }
            }
        }

        throw NSError(domain: "ZeroIdentityBridge", code: 503, userInfo: [NSLocalizedDescriptionKey: "Directory relay unreachable. Retry when online or share your QR invite directly."])
    }

    func resolveIdentity(rawTarget: String) async throws -> String {
        let target = Self.extractResolveTarget(rawTarget)
        let candidates = candidateDirectoryUrls()
        let reqTimeout: TimeInterval = hasActiveProxy ? 25.0 : 10.0
        let attempts = (hasActiveProxy && !candidates.isEmpty) ? 2 : 1
        for attempt in 0..<attempts {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
            for base in candidates {
                guard let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                      let url = URL(string: "\(base)/api/v1/identity/resolve/\(encoded)") else { continue }
                var req = URLRequest(url: url, timeoutInterval: reqTimeout)
                req.httpMethod = "GET"
                req.setValue(maskedUserAgent, forHTTPHeaderField: "User-Agent")
                do {
                    let (data, resp) = try await performRequest(req)
                    if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                       let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let inviteUrl = json["invite_url"] as? String {
                        let cleanInvite = inviteUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                        if cleanInvite.hasPrefix("zero:/") {
                            cacheIdentityMapping(key: target, inviteUrl: cleanInvite)
                            return cleanInvite
                        }
                    }
                } catch {
                    continue
                }
            }
        }

        if let cached = lookupCachedIdentity(key: target)?.trimmingCharacters(in: .whitespacesAndNewlines),
           cached.hasPrefix("zero:/") {
            return cached
        }
        if candidates.isEmpty {
            throw NSError(domain: "ZeroIdentityBridge", code: 503, userInfo: [NSLocalizedDescriptionKey: "Contact discovery broker is disabled. Share a direct QR or 1-time link."])
        }
        throw NSError(domain: "ZeroIdentityBridge", code: 404, userInfo: [NSLocalizedDescriptionKey: "Identity not found or expired"])
    }

    func cacheIdentityMapping(key: String, inviteUrl: String) {
        var dict = (UserDefaults.standard.dictionary(forKey: cacheDefaultsKey) as? [String: String]) ?? [:]
        dict[key] = inviteUrl
        UserDefaults.standard.set(dict, forKey: cacheDefaultsKey)
    }

    func lookupCachedIdentity(key: String) -> String? {
        let dict = (UserDefaults.standard.dictionary(forKey: cacheDefaultsKey) as? [String: String]) ?? [:]
        return dict[key]
    }
}

@MainActor
func provisionSilentZeroAccount(existingPhrase: String? = nil, completeOnboarding: Bool = true) async throws -> String {
    if ZeroIdentityBridge.shared.hasActiveProxy {
        _ = await TorManager.shared.ensureStarted()
    }
    let m = ChatModel.shared
    if m.currentUser == nil {
        AppChatState.shared.set(.active)
        let suffix = Int.random(in: 1000...9999)
        let profile = Profile(displayName: "Zero-\(suffix)", fullName: "", shortDescr: nil, image: nil)
        m.currentUser = try apiCreateActiveUser(profile)
        if m.users.isEmpty || m.users.allSatisfy({ $0.user.hidden }) {
            try? startChat()
        }
    }

    let conditionsId = m.conditions.currentConditions.conditionsId
    let allOpIds = m.conditions.serverOperators.map { $0.operatorId }
    if !allOpIds.isEmpty {
        if let updated = try? await acceptConditions(conditionsId: conditionsId, operatorIds: allOpIds) {
            m.conditions = updated
        }
    }

    var inviteUri = m.userAddress?.connLinkContact.connFullLink ?? ""
    for attempt in 0..<8 where inviteUri.isEmpty {
        if let created = try? await apiCreateUserAddress() {
            m.userAddress = UserContactLink(created)
            inviteUri = created.connFullLink
            if !inviteUri.isEmpty { break }
        }
        if attempt < 7 {
            try? await Task.sleep(nanoseconds: 750_000_000)
        }
    }
    if inviteUri.isEmpty {
        inviteUri = "zero:/contact"
    }

    let phrase: String
    if let provided = existingPhrase, ZeroIdentityBridge.isValid4WordPhrase(provided) {
        let normalized = ZeroIdentityBridge.normalizePhrase(provided)
        ZeroIdentityBridge.shared.currentPhrase = normalized
        phrase = normalized
    } else if let existing = ZeroIdentityBridge.shared.currentPhrase, ZeroIdentityBridge.isValid4WordPhrase(existing) {
        phrase = existing
    } else {
        let res = try await ZeroIdentityBridge.shared.provisionPhraseAndDeepLink(localCryptoInviteUrl: inviteUri)
        phrase = res.phrase
    }

    if completeOnboarding {
        onboardingStageDefault.set(.onboardingComplete)
        m.onboardingStage = .onboardingComplete
    }
    return phrase
}

struct ZeroInfo: View {
    @EnvironmentObject var m: ChatModel
    @EnvironmentObject var theme: AppTheme
    @Environment(\.colorScheme) var colorScheme: ColorScheme
    @State private var isProvisioning = false
    @State private var provisioningStatus = "Creating your private identity…"
    @State private var createdPhrase: String? = nil
    @State private var copiedCreatedPhrase = false
    @State private var showGuidedTutorial = false
    @State private var showExistingPhraseSheet = false
    @State private var showDiscoverySettings = false
    @State private var existingPhraseInput = ""
    @State private var errorMessage: String? = nil
    var onboarding: Bool

    var body: some View {
        GeometryReader { g in
            if onboarding {
                minimalistAppleOnboarding(g)
            } else {
                aboutZeroView(g)
            }
        }
        .onAppear {
            setLastVersionDefault()
        }
        .frame(maxHeight: .infinity)
        .navigationBarHidden(true)
    }

    @ViewBuilder
    private func minimalistAppleOnboarding(_ g: GeometryProxy) -> some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 16) {
                Image(theme.colors.background.isLightSurface ? "logo" : "logo-light")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 44)
                    .accessibilityLabel("Zero by Simpl")

                Text("Private by design.\nNo phone number. No accounts.")
                    .font(.subheadline)
                    .foregroundColor(theme.colors.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Spacer()

            if isProvisioning {
                VStack(spacing: 14) {
                    ProgressView()
                        .scaleEffect(1.25)
                    Text(provisioningStatus)
                        .font(.footnote)
                        .foregroundColor(theme.colors.secondary)
                }
                .padding(.bottom, 48)
            } else if let createdPhrase {
                VStack(spacing: 16) {
                    Button {
                        UIPasteboard.general.string = createdPhrase
                        copiedCreatedPhrase = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                            copiedCreatedPhrase = false
                        }
                    } label: {
                        VStack(spacing: 8) {
                            Text(copiedCreatedPhrase ? "4-WORD PHRASE COPIED" : "YOUR 4-WORD PHRASE")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(copiedCreatedPhrase ? theme.colors.primary : theme.colors.secondary)
                            Text(createdPhrase)
                                .font(.system(size: 19, weight: .bold, design: .monospaced))
                                .foregroundColor(theme.colors.onBackground)
                                .multilineTextAlignment(.center)
                            Label("Tap to copy", systemImage: "doc.on.doc")
                                .font(.caption)
                                .foregroundColor(theme.colors.primary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(18)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(theme.colors.surface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(theme.colors.secondary.opacity(0.22), lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        showGuidedTutorial = true
                    } label: {
                        Text("Setup Guide")
                            .font(.headline)
                            .foregroundColor(theme.colors.onPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                            .background(
                                Capsule()
                                    .fill(theme.colors.primary)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        finishZeroOnboarding()
                    } label: {
                        Text("Skip to Zero")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(theme.colors.secondary)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: 400)
                .padding(.horizontal, 28)
                .padding(.bottom, 48)
            } else {
                VStack(spacing: 16) {
                    Button {
                        createZeroIdentity()
                    } label: {
                        Text("Get Started")
                            .font(.headline)
                            .foregroundColor(theme.colors.onPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 56)
                            .background(
                                Capsule()
                                    .fill(theme.colors.primary)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        existingPhraseInput = ""
                        errorMessage = nil
                        showExistingPhraseSheet = true
                    } label: {
                        Text("Restore with Phrase")
                            .font(.headline)
                            .foregroundColor(theme.colors.onBackground)
                            .frame(maxWidth: .infinity)
                            .frame(height: 56)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(theme.colors.secondary.opacity(0.35), lineWidth: 1.5)
                            )
                    }
                    .buttonStyle(.plain)

                    if let errorMessage {
                        VStack(spacing: 8) {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundColor(.red)
                                .multilineTextAlignment(.center)
                            Button("Continue with Direct Links") {
                                finishZeroOnboarding()
                            }
                            .font(.footnote.weight(.medium))
                            .foregroundColor(theme.colors.primary)
                        }
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: 400)
                .padding(.horizontal, 28)
                .padding(.bottom, 48)
            }
        }
        .frame(maxWidth: .infinity, minHeight: g.size.height)
        .sheet(isPresented: $showGuidedTutorial) {
            ZeroGuidedTutorialView(allowSettingsShortcuts: false) {
                showGuidedTutorial = false
                finishZeroOnboarding()
            }
            .environmentObject(m)
            .environmentObject(theme)
        }
        .sheet(isPresented: $showExistingPhraseSheet) {
            existingPhraseSheetView
        }
        .sheet(isPresented: Binding(
            get: { m.migrationState != nil && !showExistingPhraseSheet },
            set: { _ in
                m.migrationState = nil
                MigrationToDeviceState.save(nil) }
        )) {
            NavigationView {
                VStack(alignment: .leading) {
                    MigrateToDevice(migrationState: $m.migrationState)
                }
                .navigationBarTitle("", displayMode: .inline)
                .modifier(ThemedBackground(grouped: true))
            }
        }
    }

    private var existingPhraseSheetView: some View {
        NavigationView {
            VStack(spacing: 20) {
                Text("Enter Your 4-Word Zero Phrase")
                    .font(.title3)
                    .bold()
                    .padding(.top, 24)

                Text("Example: Crimson-Velvet-Horizon-Echo")
                    .font(.footnote)
                    .foregroundColor(theme.colors.secondary)

                TextField("Crimson-Velvet-Horizon-Echo", text: $existingPhraseInput)
                    .font(.system(.body, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .autocapitalization(.words)
                    .disableAutocorrection(true)
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(uiColor: .secondarySystemBackground))
                    )
                    .padding(.horizontal, 24)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundColor(.red)
                        .padding(.horizontal, 24)
                }

                if !ZeroIdentityBridge.shared.hasActiveProxy {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "shield.slash")
                            .foregroundColor(.secondary)
                            .font(.subheadline)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Direct Network Connection")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(theme.colors.onBackground)
                            Text("Your IP address is visible to your ISP during discovery. To hide your IP, enable Tor routing in Settings.")
                                .font(.caption2)
                                .foregroundColor(theme.colors.secondary)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(uiColor: .secondarySystemBackground))
                    )
                    .padding(.horizontal, 24)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundColor(.green)
                            .font(.caption)
                        Text("Tor Active — IP Masked")
                            .font(.caption2.weight(.medium))
                            .foregroundColor(theme.colors.secondary)
                    }
                    .padding(.horizontal, 24)
                }

                Button {
                    restoreWithPhrase()
                } label: {
                    let validPhrase = ZeroIdentityBridge.isValid4WordPhrase(existingPhraseInput)
                    Text("Continue")
                        .font(.headline)
                        .foregroundColor(validPhrase ? theme.colors.onPrimary : .white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            Capsule()
                                .fill(validPhrase ? theme.colors.primary : Color.gray.opacity(0.4))
                        )
                }
                .disabled(!ZeroIdentityBridge.isValid4WordPhrase(existingPhraseInput))
                .padding(.horizontal, 24)

                Spacer()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        showExistingPhraseSheet = false
                    }
                }
            }
        }
    }

    private func createZeroIdentity() {
        isProvisioning = true
        errorMessage = nil
        provisioningStatus = "Securing your Zero identity (Argon2id)..."
        Task {
            do {
                let phrase = try await provisionSilentZeroAccount(existingPhrase: nil, completeOnboarding: false)
                await MainActor.run {
                    createdPhrase = phrase
                    isProvisioning = false
                }
            } catch {
                await MainActor.run {
                    isProvisioning = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    // mark onboarding complete once user finishes or skips guide
    private func finishZeroOnboarding() {
        onboardingStageDefault.set(.onboardingComplete)
        m.onboardingStage = .onboardingComplete
    }

    private func restoreWithPhrase() {
        let normalized = ZeroIdentityBridge.normalizePhrase(existingPhraseInput)
        guard ZeroIdentityBridge.isValid4WordPhrase(normalized) else {
            errorMessage = "Enter a valid 4-word phrase (e.g. Crimson-Velvet-Horizon-Echo)."
            return
        }
        showExistingPhraseSheet = false
        isProvisioning = true
        errorMessage = nil
        provisioningStatus = "Verifying 4-word phrase..."
        Task {
            do {
                _ = try await ZeroIdentityBridge.shared.resolveIdentity(rawTarget: normalized)
                await MainActor.run {
                    ZeroIdentityBridge.shared.currentPhrase = normalized
                    isProvisioning = false
                    if m.migrationState == nil {
                        m.migrationState = .pasteOrScanLink
                    }
                }
            } catch {
                await MainActor.run {
                    isProvisioning = false
                    errorMessage = "We couldn't find that 4-word phrase. Check it and try again."
                }
            }
        }
    }

    @ViewBuilder
    private func aboutZeroView(_ g: GeometryProxy) -> some View {
        VStack(alignment: .center, spacing: 14) {
            Image(theme.colors.background.isLightSurface ? "logo" : "logo-light")
                .resizable()
                .scaledToFit()
                .frame(height: 36)
                .accessibilityLabel("Zero")
                .padding(.top, 32)

            Text("Privacy Should Be Effortless.")
                .font(.title3)
                .fontWeight(.semibold)
                .multilineTextAlignment(.center)

            Text("Post-quantum Double Ratchet encryption over unidirectional queues, 2-hop private onion routing, XFTP media transfers, and local SQLCipher storage.")
                .font(.footnote)
                .foregroundColor(theme.colors.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            if let phrase = ZeroIdentityBridge.shared.currentPhrase {
                VStack(spacing: 6) {
                    Text("Your 4-Word Zero Phrase")
                        .font(.caption)
                        .foregroundColor(theme.colors.secondary)
                    Text(phrase)
                        .font(.system(.headline, design: .monospaced).weight(.bold))
                        .foregroundColor(theme.colors.primary)
                        .multilineTextAlignment(.center)
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemBackground))
                )
                .padding(.top, 12)
            }

            Button {
                showDiscoverySettings = true
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rendezvous Discovery")
                            .font(.caption)
                            .foregroundColor(theme.colors.secondary)
                        Text(ZeroIdentityBridge.shared.discoveryMode.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(theme.colors.onBackground)
                    }
                    Spacer()
                    Image(systemName: "slider.horizontal.3")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(theme.colors.secondary)
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemBackground))
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 4)

            Button {
                showGuidedTutorial = true
            } label: {
                Label("Start Quick Setup Guide", systemImage: "book.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(theme.colors.onPrimary)
                    .frame(maxWidth: 320)
                    .frame(height: 46)
                    .background(
                        Capsule()
                            .fill(theme.colors.primary)
                    )
            }
            .buttonStyle(.plain)
            .padding(.top, 8)

            Spacer()
        }
        .padding(.horizontal, 25)
        .frame(minHeight: g.size.height)
        .sheet(isPresented: $showGuidedTutorial) {
            ZeroGuidedTutorialView(allowSettingsShortcuts: true) {
                showGuidedTutorial = false
            }
            .environmentObject(m)
            .environmentObject(theme)
        }
        .sheet(isPresented: $showDiscoverySettings) {
            ZeroDiscoverySettingsView()
                .environmentObject(theme)
        }
    }
}

struct ZeroDiscoverySettingsView: View {
    @Environment(\.presentationMode) var presentationMode
    @EnvironmentObject var theme: AppTheme
    @State private var selectedMode: ZeroDiscoveryMode = ZeroIdentityBridge.shared.discoveryMode
    @State private var customUrlInput: String = ZeroIdentityBridge.shared.customBrokerUrl ?? ""
    @State private var statusMessage: String? = nil

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Discovery Mode").font(.caption)) {
                    ForEach(ZeroDiscoveryMode.allCases) { mode in
                        Button {
                            selectedMode = mode
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: selectedMode == mode ? "largecircle.fill.circle" : "circle")
                                    .foregroundColor(selectedMode == mode ? theme.colors.primary : theme.colors.secondary)
                                    .imageScale(.medium)
                                    .padding(.top, 2)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(mode.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(theme.colors.onBackground)
                                    Text(mode.subtitle)
                                        .font(.caption)
                                        .foregroundColor(theme.colors.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if selectedMode == .selfHosted {
                    Section(header: Text("Custom Broker HTTPS URL").font(.caption), footer: Text("Strictly connects only to this server. Zero silent fallback to Simpl servers.").font(.caption)) {
                        TextField("https://broker.example.com", text: $customUrlInput)
                            .keyboardType(.URL)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .font(.system(.body, design: .monospaced))
                    }
                }

                if let msg = statusMessage {
                    Section {
                        Text(msg)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }
            }
            .navigationBarTitle("", displayMode: .inline)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if selectedMode == .selfHosted {
                            let trimmed = customUrlInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard trimmed.lowercased().hasPrefix("https://"),
                                  let url = URL(string: trimmed),
                                  let host = url.host, !host.isEmpty else {
                                statusMessage = "Please enter a valid https:// URL"
                                return
                            }
                            ZeroIdentityBridge.shared.customBrokerUrl = trimmed
                        }
                        ZeroIdentityBridge.shared.discoveryMode = selectedMode
                        presentationMode.wrappedValue.dismiss()
                    }
                    .font(.body.weight(.bold))
                }
            }
        }
    }
}

let textSpace = Text(verbatim: " ")

let textNewLine = Text(verbatim: "\n")

struct ZeroInfo_Previews: PreviewProvider {
    static var previews: some View {
        ZeroInfo(onboarding: true)
    }
}
