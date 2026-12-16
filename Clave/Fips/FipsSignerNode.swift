import Foundation
import Observation
import Security
import os.log

private let logger = Logger(subsystem: "dev.nostr.clave", category: "fips-node")

/// The signer's own FIPS node (libnvfips, the engine Nostr Vault uses).
///
/// - It has its own key, made here and kept in this app's Keychain (no
///   access group: the NSE never sees it). The Nostr nsec never reaches the
///   mesh layer: the node only carries already-encrypted NIP-46 events
///   between the client and `FipsBunkerDoor`.
/// - It never touches a Nostr relay (`nostr_off`): clients dial it at the
///   UDP addresses in the pairing link.
/// - The node is open to any client: the NIP-46 pairing secret and per-client
///   permissions are the gate, as they are on a relay.
@MainActor
@Observable
final class FipsSignerNode {
    static let shared = FipsSignerNode()

    enum State: Equatable { case off, starting, running, failed(String) }

    private(set) var state: State = .off
    private(set) var nodeNpub: String = ""
    private(set) var udpPort: UInt16 = 0
    private(set) var addrs: [String] = []

    private static let keychainService = "dev.nostr.clavefips.fips-node"
    private static let keychainAccount = "node-nsec"
    private static let udpPortKey = "fipsNodeUDPPort"

    /// Start (idempotent): node up, door exported. Off the main thread inside.
    func start() async {
        if state == .running || state == .starting { return }
        state = .starting
        do {
            let doorPort = try await FipsBunkerDoor.shared.start()
            FipsResponseRoute.setDeliver { await FipsBunkerDoor.shared.deliver($0) }
            let port = Self.udpPort()
            let options = Self.startOptions(udpPort: port)
            let nsec = try Self.nodeNsec()
            let rc: Int32 = await Task.detached {
                let s = NvFipsStart(nsec, options)
                guard s == 0 else { return s }
                return NvFipsExport(doorPort)
            }.value
            guard rc == 0 else { throw NSError(domain: "fips", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: "FIPS node did not start (\(rc))"]) }
            nodeNpub = Self.statusNpub() ?? ""
            udpPort = port
            addrs = FipsPairing.addrs(ips: Self.advertisedIPs(), port: port)
            state = .running
            logger.notice("[node] up \(self.nodeNpub.prefix(16), privacy: .public) udp \(port, privacy: .public) door \(doorPort, privacy: .public)")
        } catch {
            state = .failed(error.localizedDescription)
            logger.error("[node] start failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func stop() {
        NvFipsUnexport()
        NvFipsStop()
        FipsResponseRoute.setDeliver(nil)
        FipsBunkerDoor.shared.stop()
        state = .off
    }

    /// The pairing link for `signerPubkey`, or nil until the node is up and has
    /// an address to advertise.
    func bunkerURI(signerPubkey: String, secret: String) -> String? {
        guard state == .running, !nodeNpub.isEmpty else { return nil }
        return FipsPairing.bunkerURI(signerPubkey: signerPubkey, nodeNpub: nodeNpub, addrs: addrs, secret: secret)
    }

    // MARK: - Config

    /// Zero relays; open to any client. `CLAVE_FIPS_UDP_BIND` (tests) binds one IP.
    nonisolated static func startOptions(udpPort: UInt16) -> String {
        var o: [String: Any] = ["nostr_off": true, "udp_port": Int(udpPort), "max_serve_bytes": 64 << 20]
        if let bind = ProcessInfo.processInfo.environment["CLAVE_FIPS_UDP_BIND"], !bind.isEmpty { o["udp_bind"] = bind }
        let data = (try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// A fixed port per install, so a pairing link stays good across launches.
    private static func udpPort() -> UInt16 {
        let d = UserDefaults.standard
        if let env = ProcessInfo.processInfo.environment["CLAVE_FIPS_UDP_PORT"], let p = UInt16(env) { return p }
        let saved = d.integer(forKey: udpPortKey)
        if (40000...49999).contains(saved) { return UInt16(saved) }
        let p = UInt16.random(in: 40000...49999)
        d.set(Int(p), forKey: udpPortKey)
        return p
    }

    /// IPs a client may dial: `CLAVE_FIPS_ADVERTISE` (comma list, tests) or
    /// this device's private IPv4 addresses.
    nonisolated static func advertisedIPs() -> [String] {
        if let env = ProcessInfo.processInfo.environment["CLAVE_FIPS_ADVERTISE"], !env.isEmpty {
            return env.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        var out: [String] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return out }
        defer { freeifaddrs(ifap) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = p {
            defer { p = ifa.pointee.ifa_next }
            guard let sa = ifa.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = Int32(ifa.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if isPrivateV4(ip), !out.contains(ip) { out.append(ip) }
        }
        return out
    }

    nonisolated static func isPrivateV4(_ ip: String) -> Bool {
        let o = ip.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4 else { return false }
        return o[0] == 10 || (o[0] == 172 && (16...31).contains(o[1])) || (o[0] == 192 && o[1] == 168)
    }

    private static func statusNpub() -> String? {
        guard let raw = NvFipsStatusJSON() else { return nil }
        defer { NvFipsFreeString(raw) }
        let json = try? JSONSerialization.jsonObject(with: Data(String(cString: raw).utf8)) as? [String: Any]
        return json?["npub"] as? String
    }

    // MARK: - Node key (never the Nostr key)

    private static func nodeNsec() throws -> String {
        if let s = loadNodeNsec() { return s }
        guard let raw = NvFipsGenerateNsec() else { throw NSError(domain: "fips", code: -1) }
        let nsec = String(cString: raw)
        NvFipsFreeString(raw)
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(nsec.utf8),
        ]
        let st = SecItemAdd(add as CFDictionary, nil)
        guard st == errSecSuccess else { throw NSError(domain: "fips-keychain", code: Int(st)) }
        return nsec
    }

    private static func loadNodeNsec() -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}
