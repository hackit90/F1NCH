import Foundation

/// Documentation ranges are deliberate. The recording never inspects addresses
/// or gateways from the recording Mac. Passive reads may occur off the UI thread.
final class RecordingNetwork {
    enum Connection { case wifi, hiddenSSID, ethernet, offline }
    private let lock = NSLock()
    private var connection = Connection.wifi
    private var sampleNumber: UInt64 = 0

    func set(_ connection: Connection) {
        lock.lock()
        self.connection = connection
        lock.unlock()
    }

    func state() -> Connection {
        lock.lock()
        defer { lock.unlock() }
        return connection
    }

    func read() -> NetworkSnapshot {
        lock.lock()
        let state = connection
        sampleNumber += 1
        let offset = sampleNumber * 125
        lock.unlock()
        let active = state != .offline
        let wireless = state == .wifi || state == .hiddenSSID
        let interface = wireless ? "en0" : "en1"
        let ipv4 = active ? [wireless ? "192.0.2.45" : "198.51.100.45"] : []
        let ipv6 = active ? ["2001:db8:12::45"] : []
        let link = NetworkLinkSnapshot(name: interface, type: wireless ? .wifi : .ethernet, isUp: active,
                                       ipv4Addresses: ipv4, ipv6Addresses: ipv6,
                                       rxPackets: active ? 82_411 + offset : nil, txPackets: active ? 23_187 + offset : nil,
                                       rxErrors: active ? 7 : nil, txErrors: active ? 0 : nil, mtu: 1500, linkRateBps: active && !wireless ? 1_000_000_000 : nil)
        let wifi = wireless ? WiFiSnapshot(interfaceName: interface, rssiDBm: -58, noiseDBm: -91, snrDB: 33,
                                           channel: 44, band: "5 GHz", security: "WPA3 Personal", txRateMbps: 866, ssid: state == .hiddenSSID ? nil : "Fluxfinch Lab",
                                           channelWidthMHz: 80, phyMode: "802.11ax") : nil
        let loopback = NetworkLinkSnapshot(name: "lo0", type: .other, isUp: true, ipv4Addresses: ["127.0.0.1"],
                                           ipv6Addresses: ["::1"], rxPackets: 4510, txPackets: 4510, rxErrors: 0, txErrors: 0, mtu: 16384)
        return NetworkSnapshot(sampledAt: Date(), primaryInterface: active ? interface : nil,
                               primaryIPv4Interface: active ? interface : nil, primaryIPv6Interface: active ? interface : nil,
                               connectionType: active ? link.type : .offline, ipv4Addresses: ipv4, ipv6Addresses: ipv6,
                               ipv4Gateway: active ? (wireless ? "192.0.2.1" : "198.51.100.1") : nil,
                               ipv6Gateway: active ? "2001:db8:12::1" : nil,
                               dnsServers: active ? ["192.0.2.53", "2001:db8:12::53"] : [],
                               links: [link, loopback], wifi: wifi)
    }
}
