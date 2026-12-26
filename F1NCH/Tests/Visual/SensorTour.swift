import AppKit

extension Tour {
    func verifyBranding() throws {
        try check(window.title == "F1NCH", "Dashboard window has the F1NCH name")
        let labels = descendants(page).compactMap { $0 as? NSTextField }.filter { !$0.isHiddenOrHasHiddenAncestor }
        try check(labels.contains { $0.stringValue == "F1NCH" }, "Full-width sidebar displays the F1NCH name")
        try check(Bundle.main.url(forResource: "F1NCH", withExtension: "icns") != nil, "Production icon is installed in the test bundle")
        guard let mark = Bundle.main.url(forResource: "F1NCHMark", withExtension: "png"),
              let image = NSImage(contentsOf: mark), image.isValid else {
            throw VisualFailure("F1NCH artwork missing from the test bundle")
        }
    }

    private func sensorRows() throws -> [String] {
        let table = try element("Sensor inventory", in: page, as: NSTableView.self)
        page.layoutSubtreeIfNeeded()
        return (0..<table.numberOfRows).map { row in
            (0..<table.numberOfColumns).compactMap { column in
                guard let view = table.view(atColumn: column, row: row, makeIfNecessary: true) else { return nil as String? }
                let fields = descendants(view).compactMap { $0 as? NSTextField }.map(\.stringValue)
                return fields.joined(separator: " ")
            }.joined(separator: " · ")
        }
    }

    private func chooseSensorGroup(_ group: String) throws {
        let picker = try element("Sensor group", in: page, as: NSPopUpButton.self)
        guard let item = picker.item(withTitle: group), let action = picker.action else {
            throw VisualFailure("Cannot choose sensor group \(group)")
        }
        picker.select(item)
        try check(picker.sendAction(action, to: picker.target), "Changed sensor group")
    }

    private func filterSensors(_ term: String) throws {
        let field = try element("Filter sensors", in: page, as: NSSearchField.self)
        window.makeFirstResponder(field)
        guard let editor = field.currentEditor() as? NSTextView else { throw VisualFailure("Sensor filter cannot receive focus") }
        editor.selectAll(nil)
        if term.isEmpty { editor.deleteBackward(nil) }
        else { editor.insertText(term, replacementRange: editor.selectedRange()) }
        try check(field.stringValue == term, "Sensor filter updated")
    }

    func sensorTour() async throws {
        try await watch("Hardware sensors · temperatures, power and fans", 3.4) { try nav(.sensors) }
        _ = try element("CPU temperature", in: page, as: GaugeCard.self)
        _ = try element("GPU temperature", in: page, as: GaugeCard.self)
        let inventory = try sensorRows()
        try check(inventory.count >= 8 && inventory.contains { $0.contains("NAND flash") },
                  "Inventory contains all measured sensor and fan groups")
        try await watch("Filter the inventory to cooling fans") { try chooseSensorGroup("Cooling") }
        let fanRows = try sensorRows()
        try check(fanRows.count == 2 && fanRows.contains { $0.contains("Fan 1") } && fanRows.contains { $0.contains("Fan 2") },
                  "Cooling filter shows both measured fans")
        try await watch("Look up a sensor by its hardware key", 2.6) {
            try chooseSensorGroup("All groups")
            try filterSensors("TH0x")
        }
        let nand = try sensorRows()
        try check(nand.count == 1 && nand[0].contains("NAND flash"), "Filter matches sensor key")
        let favorites = try element("Show favorite sensors only", in: page, as: NSButton.self)
        try await watch("Keep a temperature sensor in Favorites", 2.2) {
            try element("Favorite NAND flash (TH0x)", in: page, as: NSButton.self).performClick(nil)
            try filterSensors("")
            favorites.performClick(nil)
        }
        let saved = try sensorRows()
        try check(saved.count == 1 && saved[0].contains("NAND flash"), "Favorites narrows the full inventory")
        try element("Favorite NAND flash (TH0x)", in: page, as: NSButton.self).performClick(nil)
        let removed = try sensorRows()
        try check(removed.isEmpty, "Removing the last favorite clears the filtered inventory")
        favorites.performClick(nil)
        try await watch("Check for an unknown sensor", 1.8) { try filterSensors("no-such-sensor") }
        let empty = try sensorRows()
        try check(empty.isEmpty, "Sensor filter has an empty state")
        try await watch("Inspect a Mac without individual sensor readings", 2.3) {
            try filterSensors("")
            showFixtureSensors = false
            lastTick = -1
            tick()
        }
        let absent = try sensorRows()
        try check(!absent.contains { $0.contains("NAND flash") || $0.contains("Fan 1") }, "Missing readings clear older hardware rows")
        try await watch("Inspect hardware readings at minimum window size", 2.8) {
            bounds(570, 430)
            showFixtureSensors = true
            lastTick = -1
            tick()
            try chooseSensorGroup("CPU")
        }
        try await watch("Read the filtered inventory at minimum width", 2.2) {
            let table = try element("Sensor inventory", in: page, as: NSTableView.self)
            guard let scroll = descendants(page).compactMap({ $0 as? NSScrollView }).first(where: {
                $0.identifier?.rawValue == "Dashboard scroll area"
            }), let document = scroll.documentView, let inventory = table.enclosingScrollView?.superview else {
                throw VisualFailure("The compact sensor inventory is not reachable")
            }
            let box = inventory.convert(inventory.bounds, to: document)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, box.minY - 5)))
            scroll.reflectScrolledClipView(scroll.contentView)
            try check(scroll.contentView.bounds.origin.y > 0, "The inventory can be scrolled into view")
        }
        let cpus = try sensorRows()
        try check(cpus.contains { $0.contains("Efficiency zone 1") } && cpus.contains { $0.contains("Performance zone 1") },
                  "Both CPU zones are available in the compact inventory")
        try await watch("Restore the full hardware inventory", 2.1) {
            bounds(1060, 692)
            try chooseSensorGroup("All groups")
        }
    }
}
