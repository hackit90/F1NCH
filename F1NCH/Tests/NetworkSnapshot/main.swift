import CoreWLAN
import Darwin
import Foundation
import SystemConfiguration

var checks = 0
func check(_ value: @autoclosure () -> Bool, _ description: String) {
    if !value() { fatalError(description) }
    checks += 1
}

func prefix4(_ bytes: [UInt8], length: UInt8? = nil) -> Int? {
    var mask = sockaddr_in()
    mask.sin_len = length ?? UInt8(MemoryLayout<sockaddr_in>.size)
    withUnsafeMutableBytes(of: &mask.sin_addr) { $0.copyBytes(from: bytes) }
    return withUnsafePointer(to: &mask) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { NetworkSnapshot.prefixLength($0, family: AF_INET) }
    }
}

func prefix6(_ bytes: [UInt8]) -> Int? {
    var mask = sockaddr_in6()
    mask.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
    withUnsafeMutableBytes(of: &mask.sin6_addr) { $0.copyBytes(from: bytes) }
    return withUnsafePointer(to: &mask) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { NetworkSnapshot.prefixLength($0, family: AF_INET6) }
    }
}

check(prefix4([255, 255, 255, 192]) == 26 && prefix4([255, 255, 255, 255]) == 32, "IPv4 prefix lengths")
check(prefix4([0, 0, 0, 0]) == 0 && prefix4([255, 0, 1, 0]) == nil, "IPv4 zero and noncontiguous masks")
check(prefix4([255, 255, 255, 255], length: 6) == 16, "Short sockaddr omits trailing zero octets")
check(prefix6([UInt8](repeating: 255, count: 8) + [128] + [UInt8](repeating: 0, count: 7)) == 65,
      "Non-octet IPv6 prefix lengths")
check(prefix6([UInt8](repeating: 255, count: 16)) == 128 && NetworkSnapshot.prefixLength(nil, family: AF_INET6) == nil,
      "IPv6 full and missing masks")
check(NetworkSnapshot.flagNames(UInt32(IFF_UP | IFF_POINTOPOINT | IFF_MULTICAST)) == ["Up", "Point-to-point", "Multicast"],
      "Report only enabled interface flags")
var row = ifmibdata()
row.ifmd_data.ifi_ibytes = 1 << 48
row.ifmd_data.ifi_obytes = 1 << 39
row.ifmd_data.ifi_imcasts = 123
row.ifmd_data.ifi_omcasts = 42
row.ifmd_data.ifi_iqdrops = 0
row.ifmd_snd_drops = 6
row.ifmd_data.ifi_collisions = 1
let counters = NetworkLinkCounters(row: row, ethernet: true)
check(counters == NetworkLinkCounters(rxBytes: 1 << 48, txBytes: 1 << 39, rxMulticastPackets: 123,
                                      txMulticastPackets: 42, rxQueueDrops: 0, txQueueDrops: 6, collisions: 1)
      && NetworkLinkCounters(row: row, ethernet: false).collisions == nil, "Driver counters keep their width, meaning and direction")

let host = NetworkLinkSnapshot(name: "en8", type: .ethernet, isUp: true,
                               ipv4Addresses: ["192.0.2.12"], ipv6Addresses: ["fe80::14%en8"],
                               rxPackets: 1 << 38, txPackets: 1 << 36, rxErrors: 4, txErrors: 0,
                               prefixLengths: ["192.0.2.12": 26, "fe80::14%en8": 64], flags: ["Up"], traffic: counters)
check(host.addressesWithPrefixes(host.ipv6Addresses + ["2001:db8::3"]) == ["fe80::14%en8/64", "2001:db8::3"],
      "Address prefixes belong to the exact interface address and may be unavailable")
let tunnel = NetworkLinkSnapshot(name: "utun9", type: .vpn, isUp: true,
                                 ipv4Addresses: [], ipv6Addresses: ["2001:db8:8::2"],
                                 rxPackets: nil, txPackets: nil, rxErrors: nil, txErrors: nil)
let state4 = "State:/Network/Global/IPv4", state6 = "State:/Network/Global/IPv6"
let dnsKey = "State:/Network/Global/DNS", service = "State:/Network/Service/primary/DNS"
let link4 = ["PrimaryInterface": "en8", "PrimaryService": "primary", "Router": "192.0.2.1"]
let link6 = ["PrimaryInterface": "utun9", "Router": "fe80::1234"]

let missingStore = NetworkSnapshot.assemble(state: nil, links: [], wifi: nil)
let noRoute = NetworkSnapshot.assemble(state: [:], links: [host], wifi: nil)
check(missingStore.connectionType == .unknown, "SystemConfiguration read failure differs from no default route")
check(noRoute.connectionType == .offline && noRoute.links.count == 1 && noRoute.ipv4Gateway == nil,
      "A local link without a default route must remain inspectable")
let split = NetworkSnapshot.assemble(state: [state4: link4, state6: link6, dnsKey: ["ServerAddresses": ["::1", "::1", "192.0.2.53"]],
                                            service: ["ServerAddresses": ["192.0.2.54"]]],
                                     links: [tunnel, host], wifi: nil)
check(split.primaryInterface == "en8" && split.primaryIPv6Interface == "utun9" && split.connectionType == .ethernet,
      "IPv4 and IPv6 can have different primary interfaces")
check(split.ipv4Addresses == host.ipv4Addresses && split.ipv6Addresses == tunnel.ipv6Addresses,
      "Addresses should correspond to their own route family")
check(split.ipv4Gateway == "192.0.2.1" && split.ipv6Gateway == "fe80::1234%utun9",
      "A link-local IPv6 router requires the primary IPv6 interface as its scope")
check(split.dnsServers == ["::1", "192.0.2.53"] && split.links.first?.name == "en8",
      "Default DNS preserves search order and suppresses primary-service fallbacks when already known")
check(split.wifi == nil && split.links[0].rxPackets == 1 << 38 && split.links[1].rxErrors == nil,
      "No Wi-Fi is valid, counters keep 64 bits and unavailable counters stay unknown")
let proxyKey = "State:/Network/Global/Proxies"
let configured = NetworkSnapshot.assemble(state: [
    state4: link4, state6: ["PrimaryService": "second", "PrimaryInterface": "utun9"],
    "Setup:/Network/Service/primary/IPv4": ["ConfigMethod": "DHCP"],
    "Setup:/Network/Service/second/IPv6": ["ConfigMethod": "RouterAdvertisement"],
    "Setup:/Network/Service/primary/IPv6": ["ConfigMethod": "Manual"],
    proxyKey: ["HTTPEnable": 1, "HTTPSEnable": 0, "ProxyAutoConfigEnable": 1, "HTTPProxy": "example.invalid"]
], links: [host, tunnel], wifi: nil)
check(configured.ipv4Configuration == "DHCP" && configured.ipv6Configuration == "Router advertisement",
      "Resolve each address configuration from its family’s primary service")
check(configured.webProxyModes == ["HTTP", "Auto-config (PAC)"] && split.webProxyModes == nil,
      "Only enabled global web proxy modes are exposed; missing settings remain unknown")
let emptyProxy = NetworkSnapshot.assemble(state: [proxyKey: [:]], links: [], wifi: nil)
check(emptyProxy.webProxyModes == [], "Known empty proxy configuration")
let serviceDNS = NetworkSnapshot.assemble(state: [state4: link4, service: ["ServerAddresses": ["192.0.2.54"]]],
                                          links: [host], wifi: nil)
check(serviceDNS.dnsServers == ["192.0.2.54"] && serviceDNS.ipv6Addresses == host.ipv6Addresses,
      "Primary-service DNS fallback and locally assigned IPv6 on an IPv4-only default route")
for (router, expected) in [("fe80::a%utun9", "fe80::a%utun9"), ("2001:db8::1234", "2001:db8::1234")] {
    let v6 = NetworkSnapshot.assemble(state: [state6: ["PrimaryInterface": "utun9", "Router": router]],
                                      links: [tunnel], wifi: nil)
    check(v6.primaryInterface == "utun9" && v6.connectionType == .vpn && v6.ipv6Gateway == expected,
          "IPv6-only routes and scoped/global gateway addresses")
}
for value in ["::", "fe80::1", "not an IP", "fe80::1%"] {
    let unresolved = NetworkSnapshot.assemble(state: [state6: ["Router": value]], links: [], wifi: nil)
    check(unresolved.ipv6Gateway == nil, "Invalid, unspecified or unscoped next hop must stay unavailable")
}
check(NetworkLinkType.classify("en1", hardware: kSCNetworkInterfaceTypeIEEE80211 as String) == .wifi &&
      NetworkLinkType.classify("en1", hardware: kSCNetworkInterfaceTypeEthernet as String) == .ethernet &&
      NetworkLinkType.classify("utun3", hardware: nil) == .vpn, "Use hardware type for ambiguous enN names")

let radio = WiFiSnapshot.radio(interfaceName: "en7", rssi: -56, noise: -91, channel: 149,
                               channelBand: .band5GHz, security: .wpa3Personal, rate: 1200, ssid: nil,
                               channelWidth: .width80MHz, phy: .mode11ax, transmitPowerMW: 32)
check(radio.snrDB == 35 && radio.rssiDBm == -56 && radio.noiseDBm == -91 && radio.channel == 149 &&
      radio.channelWidthMHz == 80 && radio.phyMode == "802.11ax" && radio.hasAssociationEvidence &&
      radio.band == "5 GHz" && radio.txRateMbps == 1200 && radio.security == "WPA3 Personal" && radio.ssid == nil && radio.transmitPowerMW == 32,
      "An associated Wi-Fi link exposes available radio data with a hidden name")
let partial = WiFiSnapshot.radio(interfaceName: "en7", rssi: -56, noise: 0, channel: nil, channelBand: nil,
                                 security: .unknown, rate: 0, ssid: "", transmitPowerMW: 0)
check(partial.snrDB == nil && partial.noiseDBm == nil && partial.channel == nil && partial.band == nil &&
      partial.security == nil && partial.txRateMbps == nil && partial.ssid == nil && partial.transmitPowerMW == nil,
      "Missing signals are not measurements and unknown security does not mean open")
let unassociated = WiFiSnapshot.radio(interfaceName: "en7", rssi: 0, noise: 0, channel: 36, channelBand: .band5GHz,
                                      security: .none, rate: 0, ssid: nil)
check(!unassociated.hasAssociationEvidence, "An idle station with open security and a stale channel is not connected")
let open = WiFiSnapshot.radio(interfaceName: "en7", rssi: -63, noise: -90, channel: 36, channelBand: .band5GHz,
                              security: .none, rate: 300, ssid: nil)
check(open.hasAssociationEvidence && open.security == "Open", "Connected open networks need no visible SSID")
let encoded = try JSONEncoder().encode(split)
let decoded = try JSONDecoder().decode(NetworkSnapshot.self, from: encoded)
check(decoded == split, "The transient sample can be serialized without losing nested values")
let old = Data(#"{"name":"lo0","type":"other","isUp":true,"ipv4Addresses":[],"ipv6Addresses":[]}"#.utf8)
let legacy = try JSONDecoder().decode(NetworkLinkSnapshot.self, from: old)
check(legacy.prefixLengths == nil && legacy.traffic == nil && legacy.flags == nil,
      "Earlier snapshots have unknown supplemental link information")

// The dashboard meter counts only from an explicit, fresh sample.
func meterLink(_ name: String, _ rx: UInt64, _ tx: UInt64, up: Bool = true,
               type: NetworkLinkType = .ethernet) -> NetworkLinkSnapshot {
    NetworkLinkSnapshot(name: name, type: type, isUp: up, ipv4Addresses: [], ipv6Addresses: [],
                        rxPackets: nil, txPackets: nil, rxErrors: nil, txErrors: nil,
                        traffic: .init(rxBytes: rx, txBytes: tx, rxMulticastPackets: 0, txMulticastPackets: 0,
                                       rxQueueDrops: 0, txQueueDrops: 0, collisions: nil))
}
let start = Date(timeIntervalSince1970: 1_000)
func meterSample(_ seconds: TimeInterval, _ links: NetworkLinkSnapshot...) -> NetworkSnapshot {
    NetworkSnapshot.assemble(state: [:], links: links, wifi: nil, sampledAt: start.addingTimeInterval(seconds))
}
var meters = NetworkDataMeters()
let large: UInt64 = 1 << 58
let a = meterLink("en0", large, large)
let b = meterLink("en1", 17, 29)
meters.update(meterSample(-2, a, b))
meters.start(tunnel, at: start)
meters.start(meterLink("en0", 0, 0, up: false), at: start)
check(meters["en0"] == nil && meters["en1"] == nil && meters["utun9"] == nil, "Only explicitly selected, usable links can start")
meters.start(a, at: start)
meters.update(meterSample(-1, meterLink("en0", 4, 5)))
check(meters["en0"] == .waiting, "A stale read cannot start a new measurement")
meters.update(meterSample(0, a, b))
check(meters["en0"] == .measuring(since: start, received: 0, sent: 0), "First fresh reading starts at zero")
meters.update(meterSample(-60, meterLink("en0", large + 1, large + 1)))
check(meters["en0"] == .measuring(since: start, received: 1, sent: 1), "A clock correction cannot freeze an active byte counter")
meters.start(b, at: start)
meters.update(meterSample(1, b, meterLink("en0", large + 1, large + 2)))
meters.update(meterSample(2, meterLink("en0", large + 3, large + 7), meterLink("en1", 18, 58)))
check(meters["en0"] == .measuring(since: start, received: 3, sent: 7) &&
      meters["en1"] == .measuring(since: start.addingTimeInterval(1), received: 1, sent: 29),
      "Reordering and switching interfaces preserve independent 64-bit deltas")
meters.start(a, at: start.addingTimeInterval(3))
meters.update(meterSample(3, a, meterLink("en1", 18, 56)))
check(meters["en0"] == .measuring(since: start.addingTimeInterval(3), received: 0, sent: 0) &&
      meters["en1"] == .interrupted, "Explicit reset is local. A declining counter above its baseline invalidates the other meter")
meters.update(meterSample(4, meterLink("en0", 0, large), b))
check(meters["en0"] == .interrupted && meters["en1"] == .interrupted, "Rollback cannot underflow or silently resume")
meters.clear("en1")
check(meters["en1"] == nil && meters["en0"] == .interrupted, "Clear applies only to the selected meter")
var missingCounters = a
missingCounters.traffic = nil
for sample in [meterSample(5), meterSample(5, missingCounters), meterSample(5, meterLink("en0", large, large, up: false)),
               meterSample(5, meterLink("en0", large, large, type: .wifi))] {
    meters.start(a, at: start)
    meters.update(meterSample(4, a))
    meters.update(sample)
    check(meters["en0"] == .interrupted, "Missing, inactive or replaced interfaces require an explicit restart")
}

let live = NetworkSnapshot.read()
if let name = live.primaryInterface {
    check(live.links.contains { $0.name == name }, "The live primary interface should exist")
}
print("PASS \(checks) network snapshot checks")
