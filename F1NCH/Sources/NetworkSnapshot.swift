import CoreWLAN
import Darwin
import Foundation
import SystemConfiguration

enum NetworkLinkType: String, Codable, Equatable {
    case ethernet, wifi, vpn, cellular, other, offline, unknown

    var title: String {
        switch self {
        case .ethernet: return "Ethernet"
        case .wifi: return "Wi-Fi"
        case .vpn: return "VPN / tunnel"
        case .cellular: return "Cellular"
        case .other: return "Other"
        case .offline: return "No default route"
        case .unknown: return "Unavailable"
        }
    }

    private static let hardwareTypes: [String: Self] = [
        kSCNetworkInterfaceTypeIEEE80211 as String: .wifi, kSCNetworkInterfaceTypeEthernet as String: .ethernet,
        kSCNetworkInterfaceTypeWWAN as String: .cellular, kSCNetworkInterfaceTypeIPSec as String: .vpn,
        kSCNetworkInterfaceTypeL2TP as String: .vpn
    ]

    static func classify(_ name: String, hardware: String?) -> Self {
        if name.hasPrefix("utun") || name.hasPrefix("ipsec") { return .vpn }
        return hardware.flatMap { hardwareTypes[$0] } ?? .other
    }
}

struct NetworkLinkSnapshot: Codable, Equatable {
    let name: String
    let type: NetworkLinkType
    let isUp: Bool
    let ipv4Addresses: [String]
    let ipv6Addresses: [String]
    let rxPackets: UInt64?
    let txPackets: UInt64?
    let rxErrors: UInt64?
    let txErrors: UInt64?
    var mtu: Int? = nil
    var linkRateBps: UInt64? = nil
    var prefixLengths: [String: Int]? = nil
    var flags: [String]? = nil
    var traffic: NetworkLinkCounters? = nil

    func addressesWithPrefixes(_ addresses: [String]) -> [String] {
        addresses.map { address in
            guard let length = prefixLengths?[address] else { return address }
            return "\(address)/\(length)"
        }
    }
}

struct NetworkLinkCounters: Codable, Equatable {
    let rxBytes, txBytes: UInt64
    let rxMulticastPackets, txMulticastPackets: UInt64
    let rxQueueDrops, txQueueDrops: UInt64
    let collisions: UInt64?
}

// Each dashboard owns its meters. Never retain the snapshot (addresses, DNS,
// Wi-Fi name) or include these measurements in connection exports.
struct NetworkDataMeters {
    enum State: Equatable {
        case waiting
        case measuring(since: Date, received: UInt64, sent: UInt64)
        case interrupted
    }

    private struct Meter {
        let type: NetworkLinkType
        let requestedAt: Date
        var first: (rx: UInt64, tx: UInt64)?
        var state: State = .waiting

        mutating func update(_ link: NetworkLinkSnapshot?, at time: Date) {
            // An older read may have been in flight when the button was pressed.
            guard state != .interrupted else { return }
            if first == nil && time < requestedAt { return }
            guard let link, link.type == type, link.isUp, let data = link.traffic else {
                state = .interrupted
                return
            }
            if let first, case let .measuring(since, received, sent) = state {
                // Either counter can restart above the baseline but below our
                // most recent reading. Guard before subtracting unsigned bytes.
                guard data.rxBytes >= first.rx, data.txBytes >= first.tx,
                      data.rxBytes - first.rx >= received, data.txBytes - first.tx >= sent else {
                    state = .interrupted
                    return
                }
                state = .measuring(since: since, received: data.rxBytes - first.rx, sent: data.txBytes - first.tx)
            } else {
                first = (data.rxBytes, data.txBytes)
                state = .measuring(since: time, received: 0, sent: 0)
            }
        }
    }

    private var meters = [String: Meter]()
    subscript(_ name: String) -> State? { meters[name]?.state }

    mutating func start(_ link: NetworkLinkSnapshot, at time: Date) {
        guard link.isUp, link.traffic != nil else { return }
        meters[link.name] = Meter(type: link.type, requestedAt: time)
    }

    mutating func clear(_ name: String) { meters[name] = nil }

    mutating func update(_ snapshot: NetworkSnapshot) {
        for name in meters.keys {
            let link = snapshot.links.first { $0.name == name }
            meters[name]?.update(link, at: snapshot.sampledAt)
        }
    }
}

extension NetworkLinkCounters {
    init(row: ifmibdata, ethernet: Bool) {
        let data = row.ifmd_data
        rxBytes = data.ifi_ibytes
        txBytes = data.ifi_obytes
        rxMulticastPackets = data.ifi_imcasts
        txMulticastPackets = data.ifi_omcasts
        rxQueueDrops = data.ifi_iqdrops
        txQueueDrops = UInt64(row.ifmd_snd_drops)
        collisions = ethernet ? data.ifi_collisions : nil
    }
}

struct WiFiSnapshot: Codable, Equatable {
    let interfaceName: String
    let rssiDBm: Int?
    let noiseDBm: Int?
    let snrDB: Int?
    let channel: Int?
    let band: String?
    let security: String?
    let txRateMbps: Double?
    var ssid: String? = nil
    var channelWidthMHz: Int? = nil
    var phyMode: String? = nil
    var transmitPowerMW: Int? = nil

    // Some drivers return station mode and open security even when unassociated.
    // A channel alone can also be left over from the last scan.
    var hasAssociationEvidence: Bool {
        ssid != nil || rssiDBm != nil || txRateMbps != nil || (channel != nil && phyMode != nil)
    }

    static func radio(interfaceName: String, rssi: Int, noise: Int, channel: Int?,
                      channelBand: CWChannelBand?, security: CWSecurity, rate: Double, ssid: String?,
                      channelWidth: CWChannelWidth? = nil, phy: CWPHYMode? = nil, transmitPowerMW: Int? = nil) -> Self {
        // CoreWLAN returns 0 for unavailable RSSI, noise and transmit rate.
        let signal = (-127 ... -1).contains(rssi) ? rssi : nil
        let floor = (-127 ... -1).contains(noise) ? noise : nil
        let band: String?
        switch channelBand {
        case .band2GHz: band = "2.4 GHz"
        case .band5GHz: band = "5 GHz"
        case .band6GHz: band = "6 GHz"
        default: band = nil
        }
        return Self(interfaceName: interfaceName, rssiDBm: signal, noiseDBm: floor,
                    snrDB: signal.flatMap { s in floor.map { s - $0 } }, channel: channel.flatMap { $0 > 0 ? $0 : nil },
                    band: band, security: securityName(security), txRateMbps: rate.isFinite && rate > 0 ? rate : nil,
                    ssid: ssid.flatMap { $0.isEmpty ? nil : $0 },
                    channelWidthMHz: channelWidth.flatMap { widths[$0] }, phyMode: phy.flatMap { phyNames[$0] },
                    transmitPowerMW: transmitPowerMW.flatMap { $0 > 0 ? $0 : nil })
    }

    private static let widths: [CWChannelWidth: Int] = [
        .width20MHz: 20, .width40MHz: 40, .width80MHz: 80, .width160MHz: 160
    ]
    private static let phyNames: [CWPHYMode: String] = [
        .mode11a: "802.11a", .mode11b: "802.11b", .mode11g: "802.11g", .mode11n: "802.11n",
        .mode11ac: "802.11ac", .mode11ax: "802.11ax", .mode11be: "802.11be"
    ]

    private static func securityName(_ value: CWSecurity) -> String? {
        switch value {
        case .none: return "Open"
        case .WEP: return "WEP"
        case .dynamicWEP: return "Dynamic WEP"
        case .wpaPersonal: return "WPA Personal"
        case .wpaPersonalMixed: return "WPA/WPA2 Personal"
        case .wpa2Personal: return "WPA2 Personal"
        case .personal: return "Personal"
        case .wpaEnterprise: return "WPA Enterprise"
        case .wpaEnterpriseMixed: return "WPA/WPA2 Enterprise"
        case .wpa2Enterprise: return "WPA2 Enterprise"
        case .enterprise: return "Enterprise"
        case .wpa3Personal: return "WPA3 Personal"
        case .wpa3Enterprise: return "WPA3 Enterprise"
        case .wpa3Transition: return "WPA2/WPA3 Personal"
        case .OWE: return "Enhanced Open"
        case .oweTransition: return "Enhanced Open transition"
        default: return nil
        }
    }

    static func current(on links: [NetworkLinkSnapshot], primary: String?) -> Self? {
        let active = links.filter { $0.type == .wifi && $0.isUp }
        let candidates = active.filter { $0.name == primary } + active.filter { $0.name != primary }
        for link in candidates {
            guard let interface = CWWiFiClient.shared().interface(withName: link.name),
                  interface.powerOn(), interface.interfaceMode() == .station else { continue }
            let channel = interface.wlanChannel()
            // ssid() is permission-filtered by CoreWLAN. This app never requests
            // location access or scans for other networks.
            let result = radio(interfaceName: link.name, rssi: interface.rssiValue(), noise: interface.noiseMeasurement(),
                               channel: channel?.channelNumber, channelBand: channel?.channelBand,
                               security: interface.security(), rate: interface.transmitRate(), ssid: interface.ssid(),
                               channelWidth: channel?.channelWidth, phy: interface.activePHYMode(),
                               transmitPowerMW: interface.transmitPower())
            if result.hasAssociationEvidence { return result }
        }
        return nil
    }
}

struct NetworkSnapshot: Codable, Equatable {
    let sampledAt: Date
    let primaryInterface: String?
    let primaryIPv4Interface: String?
    let primaryIPv6Interface: String?
    let connectionType: NetworkLinkType
    let ipv4Addresses: [String]
    let ipv6Addresses: [String]
    let ipv4Gateway: String?
    let ipv6Gateway: String?
    let dnsServers: [String]
    let links: [NetworkLinkSnapshot]
    let wifi: WiFiSnapshot?
    var ipv4Configuration: String? = nil
    var ipv6Configuration: String? = nil
    var webProxyModes: [String]? = nil

    // Read on the sampler's background queue. Only local OS state is queried.
    static func read() -> Self {
        let sampledAt = Date()
        let keys = ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6", "State:/Network/Global/DNS", "State:/Network/Global/Proxies"]
        let patterns = ["State:/Network/Interface/[^/]+/Link", "State:/Network/Service/[^/]+/DNS"]
        let store = SCDynamicStoreCreate(nil, "F1NCH network" as CFString, nil, nil)
        var state = store.flatMap {
            SCDynamicStoreCopyMultiple($0, keys as CFArray, patterns as CFArray) as? [String: [String: Any]]
        }
        let setupKeys = ["IPv4", "IPv6"].compactMap { setupKey(state, family: $0) }
        if let store, !setupKeys.isEmpty,
           let setup = SCDynamicStoreCopyMultiple(store, setupKeys as CFArray, nil) as? [String: [String: Any]] {
            state?.merge(setup) { _, new in new }
        }
        let links = readLinks(state: state ?? [:])
        let preferred = primary(state, family: "IPv4") ?? primary(state, family: "IPv6")
        return assemble(state: state, links: links, wifi: WiFiSnapshot.current(on: links, primary: preferred), sampledAt: sampledAt)
    }

    private static func primary(_ state: [String: [String: Any]]?, family: String) -> String? {
        let name = state?["State:/Network/Global/" + family]?[kSCDynamicStorePropNetPrimaryInterface as String] as? String
        return name.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func setupKey(_ state: [String: [String: Any]]?, family: String) -> String? {
        guard let service = state?["State:/Network/Global/" + family]?[kSCDynamicStorePropNetPrimaryService as String] as? String,
              !service.isEmpty else { return nil }
        return "Setup:/Network/Service/" + service + "/" + family
    }

    private static func configuration(_ state: [String: [String: Any]]?, family: String) -> String? {
        guard let key = setupKey(state, family: family), let method = state?[key]?["ConfigMethod"] as? String else { return nil }
        switch method {
        case "Automatic", "BOOTP", "DHCP", "Manual", "PPP", "6to4": return method
        case "INFORM": return "DHCP with manual address"
        case "LinkLocal": return "Link-local"
        case "RouterAdvertisement": return "Router advertisement"
        default: return nil
        }
    }

    private static func webProxyModes(_ settings: [String: Any]?) -> [String]? {
        guard let settings else { return nil }
        let switches = [(kSCPropNetProxiesHTTPEnable, "HTTP"), (kSCPropNetProxiesHTTPSEnable, "HTTPS"),
                        (kSCPropNetProxiesSOCKSEnable, "SOCKS"), (kSCPropNetProxiesProxyAutoConfigEnable, "Auto-config (PAC)"),
                        (kSCPropNetProxiesProxyAutoDiscoveryEnable, "Auto-discovery")]
        return switches.compactMap { (settings[$0.0 as String] as? NSNumber)?.boolValue == true ? $0.1 : nil }
    }

    static func assemble(state: [String: [String: Any]]?, links: [NetworkLinkSnapshot], wifi: WiFiSnapshot?,
                         sampledAt: Date = Date()) -> Self {
        let v4 = primary(state, family: "IPv4"), v6 = primary(state, family: "IPv6")
        let uplink = v4 ?? v6
        let addresses4 = links.first { $0.name == (v4 ?? uplink) }?.ipv4Addresses ?? []
        let addresses6 = links.first { $0.name == (v6 ?? uplink) }?.ipv6Addresses ?? []
        let kind: NetworkLinkType
        if let uplink {
            kind = links.first { $0.name == uplink }?.type ?? .unknown
        } else { kind = state == nil ? .unknown : .offline }
        let global4 = state?["State:/Network/Global/IPv4"]
        let global6 = state?["State:/Network/Global/IPv6"]
        let gateway4 = global4?[kSCPropNetIPv4Router as String] as? String
        let gateway6 = global6?[kSCPropNetIPv6Router as String] as? String
        let dnsKey = kSCPropNetDNSServerAddresses as String
        var dns = state?["State:/Network/Global/DNS"]?[dnsKey] as? [String] ?? []
        if dns.isEmpty {
            // Only fall back to a primary service. Supplemental split-DNS servers
            // can be restricted to specific domains and are not default resolvers.
            for family in [global4, global6] {
                guard let id = family?[kSCDynamicStorePropNetPrimaryService as String] as? String else { continue }
                dns += state?["State:/Network/Service/" + id + "/DNS"]?[dnsKey] as? [String] ?? []
            }
        }
        var seen = Set<String>()
        dns = dns.filter { !$0.isEmpty && seen.insert($0).inserted }
        let sorted = links.sorted { a, b in
            func rank(_ l: NetworkLinkSnapshot) -> Int {
                if l.name == uplink { return 0 }
                if l.name == v6 { return 1 }
                if l.name == "lo0" { return 4 }
                return l.isUp ? 2 : 3
            }
            return rank(a) == rank(b) ? a.name.localizedStandardCompare(b.name) == .orderedAscending : rank(a) < rank(b)
        }
        return Self(sampledAt: sampledAt, primaryInterface: uplink, primaryIPv4Interface: v4, primaryIPv6Interface: v6,
                    connectionType: kind, ipv4Addresses: addresses4, ipv6Addresses: addresses6,
                    ipv4Gateway: usableGateway4(gateway4), ipv6Gateway: usableGateway6(gateway6, interface: v6),
                    dnsServers: dns, links: sorted, wifi: wifi, ipv4Configuration: configuration(state, family: "IPv4"),
                    ipv6Configuration: configuration(state, family: "IPv6"), webProxyModes: webProxyModes(state?["State:/Network/Global/Proxies"]))
    }

    private static func usableGateway4(_ address: String?) -> String? {
        var raw = in_addr()
        guard let address, inet_pton(AF_INET, address, &raw) == 1, raw.s_addr != 0 else { return nil }
        return address
    }

    private static func usableGateway6(_ address: String?, interface: String?) -> String? {
        guard let address else { return nil }
        let parts = address.components(separatedBy: "%")
        guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        var raw = in6_addr()
        guard inet_pton(AF_INET6, parts[0], &raw) == 1,
              withUnsafeBytes(of: raw, { $0.contains { $0 != 0 } }) else { return nil }
        let result = scopedIPv6(address, interface: interface)
        // A link-local router can only be addressed if its zone is known.
        return isLinkLocal(raw) && !result.contains("%") ? nil : result
    }

    private static func isLinkLocal(_ address: in6_addr) -> Bool {
        withUnsafeBytes(of: address) { $0[0] == 0xfe && ($0[1] & 0xc0) == 0x80 }
    }

    static func scopedIPv6(_ address: String, interface: String?) -> String {
        guard let interface, !interface.isEmpty, !address.contains("%") else { return address }
        var raw = in6_addr()
        guard inet_pton(AF_INET6, address, &raw) == 1, isLinkLocal(raw) else { return address }
        return address + "%" + interface
    }

    private struct InterfaceAddresses {
        var flags: UInt32 = 0
        var v4 = [String]()
        var v6 = [String]()
        var prefixes = [String: Int]()
    }

    static func flagNames(_ flags: UInt32) -> [String] {
        let names = [(IFF_UP, "Up"), (IFF_RUNNING, "Running"), (IFF_LOOPBACK, "Loopback"),
                     (IFF_POINTOPOINT, "Point-to-point"), (IFF_BROADCAST, "Broadcast"), (IFF_MULTICAST, "Multicast")]
        return names.compactMap { (flags & UInt32($0.0)) != 0 ? $0.1 : nil }
    }

    // Darwin may omit trailing zero bytes from a sockaddr netmask. Inspect only
    // the address portion and reject masks that cannot be represented in CIDR.
    static func prefixLength(_ mask: UnsafePointer<sockaddr>?, family: Int32) -> Int? {
        let offset: Int, maximum: Int
        switch family {
        case AF_INET:
            offset = MemoryLayout<sockaddr_in>.offset(of: \.sin_addr)!
            maximum = 4
        case AF_INET6:
            offset = MemoryLayout<sockaddr_in6>.offset(of: \.sin6_addr)!
            maximum = 16
        default: return nil
        }
        guard let mask else { return nil }
        let bytes = UnsafeRawBufferPointer(start: mask, count: Int(mask.pointee.sa_len))
        var prefix = 0, seenZero = false
        for byte in bytes.dropFirst(offset).prefix(maximum) {
            for shift in (0..<8).reversed() {
                if byte & (1 << shift) == 0 { seenZero = true }
                else if seenZero { return nil }
                else { prefix += 1 }
            }
        }
        return prefix
    }

    private static func readLinks(state: [String: [String: Any]]) -> [NetworkLinkSnapshot] {
        let hardware = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        var types = [String: String]()
        for item in hardware {
            if let name = SCNetworkInterfaceGetBSDName(item) as String?,
               let type = SCNetworkInterfaceGetInterfaceType(item) as String? { types[name] = type }
        }
        let counts = packetCounters()
        var addresses = [String: InterfaceAddresses]()
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }
        defer { freeifaddrs(head) }
        var node = head
        while let current = node {
            let entry = current.pointee
            node = entry.ifa_next
            guard let namePointer = entry.ifa_name else { continue }
            let name = String(cString: namePointer)
            addresses[name, default: InterfaceAddresses()].flags = entry.ifa_flags
            guard let addr = entry.ifa_addr else { continue }
            let af = Int32(addr.pointee.sa_family)
            guard af == AF_INET || af == AF_INET6 else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buffer, socklen_t(buffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let raw = String(cString: buffer)
            let ip = af == AF_INET6 ? scopedIPv6(raw, interface: name) : raw
            if af == AF_INET { addresses[name]?.v4.append(ip) }
            else { addresses[name]?.v6.append(ip) }
            if let prefix = prefixLength(entry.ifa_netmask, family: af) { addresses[name]?.prefixes[ip] = prefix }
        }
        return addresses.map { name, info in
            let active = state["State:/Network/Interface/" + name + "/Link"]?[kSCPropNetLinkActive as String] as? Bool
            let up = (info.flags & UInt32(IFF_UP)) != 0
            let running = (info.flags & UInt32(IFF_RUNNING)) != 0
            let row = counts[name]
            let data = row?.ifmd_data
            let type = NetworkLinkType.classify(name, hardware: types[name])
            let connected = up && (active ?? running)
            let mtu = data.flatMap { $0.ifi_mtu > 0 ? Int($0.ifi_mtu) : nil }
            // Nominal driver-reported physical link rate, not current traffic.
            // A virtual interface can have an arbitrary placeholder line speed.
            let physical = type == .ethernet || type == .wifi || type == .cellular
            let rate = data?.ifi_baudrate
            let lineRate = rate.flatMap { connected && physical && $0 > 0 && $0 != UInt64.max && $0 != UInt64(UInt32.max) ? $0 : nil }
            return NetworkLinkSnapshot(name: name, type: type, isUp: connected,
                                       ipv4Addresses: info.v4, ipv6Addresses: info.v6,
                                       rxPackets: data?.ifi_ipackets, txPackets: data?.ifi_opackets,
                                       rxErrors: data?.ifi_ierrors, txErrors: data?.ifi_oerrors,
                                       mtu: mtu, linkRateBps: lineRate, prefixLengths: info.prefixes,
                                       flags: flagNames(info.flags), traffic: row.map { NetworkLinkCounters(row: $0, ethernet: type == .ethernet) })
        }
    }

    // ifaddrs carries 32-bit counters on Darwin. The kernel's interface MIB
    // provides 64-bit packet and error counters, even on long-running links.
    private static func packetCounters() -> [String: ifmibdata] {
        var mib = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFALLDATA, 0, IFDATA_GENERAL]
        let levels = UInt32(mib.count), stride = MemoryLayout<ifmibdata>.stride
        var size = 0
        guard sysctl(&mib, levels, nil, &size, nil, 0) == 0 else { return [:] }
        var rows = [ifmibdata](repeating: ifmibdata(), count: size / stride + 8)
        size = rows.count * stride
        let result = rows.withUnsafeMutableBufferPointer { sysctl(&mib, levels, $0.baseAddress, &size, nil, 0) }
        guard result == 0 else { return [:] }
        var counters = [String: ifmibdata]()
        for row in rows.prefix(size / stride) {
            let name = withUnsafeBytes(of: row.ifmd_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            counters[name] = row
        }
        return counters
    }
}
