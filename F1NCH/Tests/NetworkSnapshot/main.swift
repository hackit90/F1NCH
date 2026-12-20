import CoreWLAN
import Foundation
import SystemConfiguration

func check(_ value: @autoclosure () -> Bool, _ description: String) {
    if !value() { fatalError(description) }
}

let host = NetworkLinkSnapshot(name: "en8", type: .ethernet, isUp: true,
                               ipv4Addresses: ["192.0.2.12"], ipv6Addresses: ["fe80::14%en8"],
                               rxPackets: 1 << 38, txPackets: 1 << 36, rxErrors: 4, txErrors: 0)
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
                               channelWidth: .width80MHz, phy: .mode11ax)
check(radio.snrDB == 35 && radio.rssiDBm == -56 && radio.noiseDBm == -91 && radio.channel == 149 &&
      radio.channelWidthMHz == 80 && radio.phyMode == "802.11ax" && radio.hasAssociationEvidence &&
      radio.band == "5 GHz" && radio.txRateMbps == 1200 && radio.security == "WPA3 Personal" && radio.ssid == nil,
      "An associated Wi-Fi link exposes available radio data with a hidden name")
let partial = WiFiSnapshot.radio(interfaceName: "en7", rssi: -56, noise: 0, channel: nil, channelBand: nil,
                                 security: .unknown, rate: 0, ssid: "")
check(partial.snrDB == nil && partial.noiseDBm == nil && partial.channel == nil && partial.band == nil &&
      partial.security == nil && partial.txRateMbps == nil && partial.ssid == nil,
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
let live = NetworkSnapshot.read()
if let name = live.primaryInterface {
    check(live.links.contains { $0.name == name }, "The live primary interface should exist")
}
print("PASS dual-stack, IPv6/VPN, link-local scope, DNS fallback, offline and unknown routes, 64-bit counters, Wi-Fi signals and live acquisition")
