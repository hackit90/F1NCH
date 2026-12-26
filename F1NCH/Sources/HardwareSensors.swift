import Darwin
import Foundation
import IOKit.hidsystem

struct HardwareSensorReading: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let group: String
    let value: Double
    let unit: String
    var inferredUnit: Bool? = nil
}

// Key locations and units from the Stats sensor catalog at the revision in
// ThirdPartyNotices.txt. Only named channels feed the dashboard summaries.
struct SMCSensor {
    let key: String
    let name: String
    let group: String
    let unit: String
    let inferredUnit: Bool

    init(_ key: String, _ name: String, _ group: String, _ unit: String = "°C", inferredUnit: Bool = false) {
        self.key = key
        self.name = name
        self.group = group
        self.unit = unit
        self.inferredUnit = inferredUnit
    }

    func reading(_ value: Double) -> HardwareSensorReading? {
        guard value.isFinite else { return nil }
        switch unit {
        case "°C": guard (1..<150).contains(value) else { return nil }
        case "W":
            let validPower = group == "Battery" ? abs(value) < 2_000 : (0..<2_000).contains(value)
            guard validPower else { return nil }
        case "V": guard (0..<100).contains(value) else { return nil }
        case "A": guard abs(value) < 200 else { return nil }
        case "RPM": guard (0...15_000).contains(value) else { return nil }
        default: return nil
        }
        return HardwareSensorReading(id: key, name: name, group: group, value: value, unit: unit,
                                     inferredUnit: inferredUnit ? true : nil)
    }

    // Only consider indexed, alphanumeric measurement families. An unfamiliar
    // rail cannot be attributed to a particular component from its prefix.
    static func candidate(_ key: String) -> Self? {
        let bytes = key.utf8
        guard bytes.count == 4, bytes.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }), bytes.contains(where: { (48...57).contains($0) }) else { return nil }
        switch key.first {
        case "T": return Self(key, "Temperature", "Other", "°C", inferredUnit: true)
        case "P": return Self(key, "Power", "Other", "W", inferredUnit: true)
        case "V": return Self(key, "Voltage", "Other", "V", inferredUnit: true)
        case "I": return Self(key, "Current", "Other", "A", inferredUnit: true)
        default: return nil
        }
    }

    func acceptsDiscovery(type: String, size: UInt32, flags: UInt8) -> Bool {
        // Readable only. Reject writable and constant entries, as well
        // as counters, strings, bitfields and unfamiliar fixed-point encodings.
        guard flags & 0xc8 == 0x80 else { return false }
        if size == 4 && type == "flt " { return true }
        guard size == 2 else { return false }
        switch unit {
        case "°C": return type == "sp78"
        case "W": return ["sp96","sp87","fp88","fpa6"].contains(type)
        case "V": return ["fp2e","fp4c","fp5b","fp6a","fp88"].contains(type)
        case "A": return ["sp5a","sp69","sp78","fp5b","fp6a"].contains(type)
        default: return false
        }
    }

    static func processorCatalog(brand: String?) -> (cpu: [Self], gpu: [Self]) {
        if brand?.hasPrefix("Intel") == true {
            return ([Self("TC0D", "CPU diode", "CPU"), Self("TC0P", "CPU proximity", "CPU")],
                    [Self("TG0D", "GPU diode", "GPU"), Self("TG0P", "GPU proximity", "GPU")])
        }
        let first: [String], performance: [String], graphics: [String]
        var firstKind = "Efficiency zone"
        switch brand {
        case "Apple M1", "Apple M1 Pro", "Apple M1 Max", "Apple M1 Ultra":
            first = ["Tp09", "Tp0T"]
            performance = ["Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b"]
            graphics = ["Tg05", "Tg0D", "Tg0L", "Tg0T"]
        case "Apple M2", "Apple M2 Pro", "Apple M2 Max", "Apple M2 Ultra":
            first = ["Tp1h", "Tp1t", "Tp1p", "Tp1l"]
            performance = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j"]
            graphics = ["Tg0f", "Tg0j"]
        case "Apple M3", "Apple M3 Pro", "Apple M3 Max", "Apple M3 Ultra":
            first = ["Te05", "Te0L", "Te0P", "Te0S"]
            performance = ["Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E", "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E"]
            graphics = ["Tf14", "Tf18", "Tf19", "Tf1A", "Tf24", "Tf28", "Tf29", "Tf2A"]
        case "Apple M4", "Apple M4 Pro", "Apple M4 Max":
            first = ["Te05", "Te0S", "Te09", "Te0H"]
            performance = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"]
            graphics = (brand == "Apple M4" ? ["Tg0G", "Tg0H"] : ["Tg1U", "Tg1k"]) + ["Tg0K", "Tg0L", "Tg0d", "Tg0e", "Tg0j", "Tg0k"]
        case "Apple M5", "Apple M5 Pro", "Apple M5 Max", "Apple M5 Ultra":
            firstKind = "Super-core zone"
            first = ["Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Tp0K"]
            performance = ["Tp0O", "Tp0R", "Tp0U", "Tp0X", "Tp0a", "Tp0d", "Tp0g", "Tp0j", "Tp0m", "Tp0p", "Tp0u", "Tp0y"]
            graphics = ["Tg0U", "Tg0X", "Tg0d", "Tg0g", "Tg0j", "Tg1Y", "Tg1c", "Tg1g"]
        default: return ([], [])
        }
        func zones(_ keys: [String], _ name: String, _ group: String) -> [Self] {
            keys.enumerated().map { Self($0.element, name + " " + String($0.offset + 1), group) }
        }
        return (zones(first, firstKind, "CPU") + zones(performance, "Performance zone", "CPU"), zones(graphics, "GPU zone", "GPU"))
    }

    static func catalog(brand: String?) -> [Self] {
        var rows = [
            Self("Tm0P", "Mainboard", "System"), Self("TW0P", "Wi-Fi module", "System"),
            Self("TL0P", "Display proximity", "System"), Self("TTLD", "Thunderbolt left", "System"),
            Self("TTRD", "Thunderbolt right", "System"), Self("PCPC", "CPU package power", "CPU", "W"),
            Self("PCTR", "CPU total power", "CPU", "W"), Self("PG0C", "GPU power", "GPU", "W"),
            Self("PMTR", "Memory power", "Memory", "W"), Self("VM0R", "Memory voltage", "Memory", "V"),
            Self("PDTR", "DC input power", "Power", "W"), Self("VD0R", "DC input voltage", "Power", "V"),
            Self("ID0R", "DC input current", "Power", "A"), Self("VP0R", "12 V rail", "Power", "V"),
            Self("PPBR", "Battery power", "Battery", "W"), Self("IBAC", "Battery current", "Battery", "A")
        ]
        if brand?.hasPrefix("Intel") == true {
            rows += [Self("TC0H", "CPU heatsink", "CPU"), Self("TCAD", "CPU package", "CPU"),
                     Self("TG0H", "GPU heatsink", "GPU"), Self("Tp0P", "Power board", "Power"),
                     Self("TB1T", "Battery temperature", "Battery")]
            for slot in 1...4 {
                for bank in ["A", "B"] {
                    rows.append(Self("TM" + bank + String(slot), "Riser " + bank + " · slot " + String(slot), "Memory"))
                }
            }
            for disk in 0...3 {
                for zone in ["A", "B", "C"] {
                    rows.append(Self("TH" + String(disk) + zone, "Disk " + String(disk + 1) + " · zone " + zone, "Storage"))
                }
            }
        } else if brand?.hasPrefix("Apple ") == true {
            rows += [Self("TH0x", "NAND flash", "Storage"), Self("TaLP", "Airflow left", "System"),
                     Self("TaRF", "Airflow right", "System"), Self("TB1T", "Battery temperature 1", "Battery"),
                     Self("TB2T", "Battery temperature 2", "Battery")]
            let memory: [String]
            let family = brand?.split(separator: " ").dropFirst().first
            if family == "M1" { memory = ["Tm02", "Tm06", "Tm08", "Tm09"] }
            else if family == "M4" { memory = ["Tm0p", "Tm1p", "Tm2p"] }
            else { memory = [] }
            for (index, key) in memory.enumerated() {
                rows.append(Self(key, "Memory zone " + String(index + 1), "Memory"))
            }
        }
        return rows
    }
}

// Read only built-in temperature services. The event accessors are part of
// Apple's IOHIDFamily but are not declared in every macOS SDK. A future OS
// without them still gets the independent SMC inventory.
// https://github.com/apple-oss-distributions/IOHIDFamily/blob/main/IOHIDFamily/IOHIDEvent.cpp
final class ThermalHIDReader {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<IOHIDEventSystemClient>?
    private typealias CopyEvent = @convention(c) (IOHIDServiceClient, Int32, CFTypeRef?, UInt32) -> Unmanaged<CFTypeRef>?
    private typealias FloatField = @convention(c) (CFTypeRef, UInt32) -> Double
    private struct Bank {
        let key: String
        let name: String
        let group: String
        var services: [IOHIDServiceClient]
    }
    private let client: IOHIDEventSystemClient?
    private let copyEvent: CopyEvent?
    private let floatField: FloatField?
    private var banks: [Bank]?
    private var lastDiscovery: TimeInterval?

    init() {
        // IOKit is already linked. RTLD_DEFAULT resolves its available exports.
        let loaded = UnsafeMutableRawPointer(bitPattern: -2)
        let make = dlsym(loaded, "IOHIDEventSystemClientCreate").map { unsafeBitCast($0, to: Create.self) }
        copyEvent = dlsym(loaded, "IOHIDServiceClientCopyEvent").map { unsafeBitCast($0, to: CopyEvent.self) }
        floatField = dlsym(loaded, "IOHIDEventGetFloatValue").map { unsafeBitCast($0, to: FloatField.self) }
        client = make?(kCFAllocatorDefault)?.takeRetainedValue()
    }

    func read() -> [HardwareSensorReading] {
        guard let client, let copyEvent, let floatField else { return [] }
        let now = ProcessInfo.processInfo.systemUptime
        if banks == nil || now - (lastDiscovery ?? now) >= 600 {
            banks = discover(client)
            lastDiscovery = now
        }
        let temperature: Int32 = 15
        let readings: [HardwareSensorReading] = (banks ?? []).compactMap { bank in
            var peak: Double?
            for service in bank.services {
                guard let event = copyEvent(service, temperature, nil, 0)?.takeRetainedValue() else { continue }
                let value = floatField(event, UInt32(temperature) << 16)
                if (1..<150).contains(value) { peak = max(peak ?? value, value) }
            }
            guard let peak else { return nil }
            // Multiple controllers can publish the same product label. Expose
            // their measured maximum explicitly without recording device IDs.
            let label = bank.name + (bank.services.count > 1 ? " (peak)" : "")
            return HardwareSensorReading(id: "HID:" + bank.key, name: label, group: bank.group, value: peak, unit: "°C")
        }
        // Services can be replaced after sleep. Re-discover on the next slow
        // pass if every previously available channel went away.
        if readings.isEmpty, banks?.isEmpty == false { banks = nil }
        return readings
    }

    private func discover(_ client: IOHIDEventSystemClient) -> [Bank] {
        let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []
        var result = [String: Bank]()
        for service in services where IOHIDServiceClientConformsTo(service, 0xff00, 5) != 0 {
            guard IOHIDServiceClientCopyProperty(service, "Built-In" as CFString) as? Bool == true,
                  let product = IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String,
                  let (name, group) = Self.label(product) else { continue }
            result[product, default: Bank(key: product, name: name, group: group, services: [])].services.append(service)
        }
        return result.values.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
    }

    static func label(_ product: String) -> (name: String, group: String)? {
        let patterns = [("PMU tdie", "", "PMU die ", "Power"), ("PMU tdev", "", "PMU device ", "Power"),
                        ("pACC MTR Temp Sensor", "", "Performance zone ", "CPU"),
                        ("eACC MTR Temp Sensor", "", "Efficiency zone ", "CPU"),
                        ("GPU MTR Temp Sensor", "", "GPU zone ", "GPU"),
                        ("NAND CH", " temp", "NAND channel ", "Storage"),
                        ("ANE MTR Temp Sensor", "", "Neural Engine zone ", "System"),
                        ("ISP MTR Temp Sensor", "", "Image processor zone ", "System"),
                        ("SOC MTR Temp Sensor", "", "SoC zone ", "System")]
        for (prefix, suffix, name, group) in patterns where product.hasPrefix(prefix) && product.hasSuffix(suffix) {
            let digits = product.dropFirst(prefix.count).dropLast(suffix.count)
            guard !digits.isEmpty, digits.count <= 2, digits.utf8.allSatisfy({ (48...57).contains($0) }) else { continue }
            return (name + digits, group)
        }
        return nil
    }
}
