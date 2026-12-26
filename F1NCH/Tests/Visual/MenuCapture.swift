import AppKit

extension Tour {
    /// macOS hosts native menu popups outside the app's window capture. Select
    /// the actual NSMenuItems and record the live status button as it changes.
    func recordMenu(_ menu: NSMenu) async throws {
        let hidden = TrayMetric.allCases.filter { ![.cpu, .ram, .power].contains($0) }
        let button = try statusButton()
        guard let fullWidth = button.image?.size.width else {
            throw VisualFailure("The status button has no graphic")
        }

        func chooseReadouts(hide: Bool) throws {
            for metric in hidden {
                let index = menu.indexOfItem(withTitle: metric.title)
                guard index >= 0, let item = menu.item(at: index), item.isEnabled else {
                    throw VisualFailure("Missing readout option: \(metric.title)")
                }
                menu.performActionForItem(at: index)
                try check(item.state == (hide ? .off : .on), "Applied readout selection: \(metric.title)")
            }
            let description = button.accessibilityLabel() ?? ""
            for metric in TrayMetric.allCases {
                let shouldAppear = !hide || !hidden.contains(metric)
                try check(description.contains(metric.title + " ") == shouldAppear,
                          "Readout selection matches the status button: \(metric.title)")
            }
            guard let width = button.image?.size.width else { throw VisualFailure("Selected readouts are empty") }
            try check(hide ? width < fullWidth * 0.75 : width > fullWidth * 0.9, "Status graphic resized after menu selection")
        }

        try await watch("Readout selection · keep CPU, memory and power", 2.8) { try chooseReadouts(hide: true) }
        try await watch("Readout selection · restore all readouts", 2.4) { try chooseReadouts(hide: false) }
    }
}
