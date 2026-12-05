import AppKit

struct NamedLayout: Codable {
    let id: UUID
    var name: String
    var windows: [SavedWindow]
}

struct LayoutLibrary {
    var layouts = [NamedLayout]()
    let url: URL

    init() throws {
        let support = try FileManager.default.url(for: .applicationSupportDirectory,
                                                  in: .userDomainMask,
                                                  appropriateFor: nil, create: false)
        let directory = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "WindowLayouts",
                                                       isDirectory: true)
        try self.init(url: directory.appendingPathComponent("layouts.json"))
    }

    init(url: URL) throws {
        self.url = url
        do {
            layouts = try JSONDecoder().decode([NamedLayout].self, from: Data(contentsOf: url))
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            // The first save creates the library.
        }
    }

    mutating func write(_ replacement: [NamedLayout]) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(replacement).write(to: url, options: [.atomic])
        layouts = replacement
    }
}

@main
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let engine = WindowEngine()
    private let hotkeys = WindowHotkeys()
    private let clipboard = ClipboardHistory()
    private lazy var clipboardPicker = ClipboardPicker(history: clipboard, notify: { [weak self] in self?.toast($0) })
    private var accessRefresh: Timer?
    private let grid = WindowGridPicker()
    private var library: LayoutLibrary?
    private var libraryLoadError: String?
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var guide: NSPanel?
    private var permissionLabel: NSTextField?
    private var permissionButton: NSButton?
    private var notice: NSPanel?
    private var dismissNotice: DispatchWorkItem?
    private var unavailableShortcuts = [String]()
    private var name: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "Window Layouts"
    }

    static func main() {
        let args = CommandLine.arguments
        if args.contains(where: { ["--self-test", "--live-test", "--clipboard-test", "--fixture"].contains($0) || $0.hasPrefix("--fixture-") }) {
            exit(WindowVerification.run(arguments: args))
        }
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { library = try LayoutLibrary() } catch { libraryLoadError = error.localizedDescription }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: name)
            button.image?.isTemplate = true
            button.toolTip = name
            button.setAccessibilityLabel(name)
        }
        menu.delegate = self
        statusItem.menu = menu
        clipboard.start()
        hotkeys.onClipboard = { [weak self] in self?.showClipboard(nil) }
        hotkeys.onGrid = { [weak self] in self?.pickRegion(nil) }
        hotkeys.onMenu = { [weak self] in self?.statusItem.button?.performClick(nil) }
        unavailableShortcuts = hotkeys.register { [weak self] position in self?.snap(position, directional: true) }
        showGuide(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showGuide(nil)
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        refreshAccess()
    }

    private func item(_ label: String, _ selector: Selector, value: Any? = nil) -> NSMenuItem {
        let result = NSMenuItem(title: label, action: selector, keyEquivalent: "")
        result.target = self
        result.representedObject = value
        return result
    }

    private func section(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func group(_ title: String, items: [NSMenuItem]) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        items.forEach(submenu.addItem)
        entry.submenu = submenu
        return entry
    }

    private func snapItem(_ position: SnapPosition) -> NSMenuItem {
        var title = position.title
        if let shortcut = WindowHotkeys.label(for: position), !unavailableShortcuts.contains(shortcut) { title += "   " + shortcut }
        return item(title, #selector(snapFromMenu(_:)), value: position.rawValue)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if !engine.trusted(prompt: false) {
            menu.addItem(item("Enable Accessibility…", #selector(enableAccess(_:))))
            menu.addItem(.separator())
        }
        menu.addItem(item("Arrange All Windows Evenly", #selector(arrangeEvenly(_:))))
        let historyTitle = unavailableShortcuts.contains("⇧⌘V") ? "Clipboard History…" : "Clipboard History…   ⇧⌘V"
        menu.addItem(item(historyTitle, #selector(showClipboard(_:))))
        menu.addItem(.separator())
        menu.addItem(section("Focused Window"))
        for position: SnapPosition in [.left, .right, .top, .bottom, .maximize, .restore] {
            menu.addItem(snapItem(position))
        }
        let otherGroups: [[SnapPosition]] = [
            [.topLeft, .topRight, .bottomLeft, .bottomRight],
            [.leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds],
            [.center, .previousDisplay, .nextDisplay]
        ]
        var more: [NSMenuItem] = []
        for positions in otherGroups {
            if !more.isEmpty { more.append(.separator()) }
            more.append(contentsOf: positions.map(snapItem))
        }
        menu.addItem(group("More Positions", items: more))
        menu.addItem(item(unavailableShortcuts.contains("⌃⌥⌘G") ? "Choose Grid Region…" : "Choose Grid Region…   ⌃⌥⌘G", #selector(pickRegion(_:))))
        menu.addItem(.separator())
        menu.addItem(section("Workspace Layouts"))
        menu.addItem(item("Save Current Layout…", #selector(saveCurrent(_:))))
        if let library, !library.layouts.isEmpty {
            let layouts = library.layouts.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            for layout in layouts {
                let entry = item(layout.name, #selector(applyLayout(_:)), value: layout.id)
                entry.image = NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: nil)
                entry.toolTip = "Apply layout · " + countText(layout.windows.count)
                menu.addItem(entry)
            }
            menu.addItem(group("Manage Layouts", items: layouts.map { layout in
                group(layout.name, items: [
                    item("Update From Current Windows…", #selector(updateLayout(_:)), value: layout.id),
                    item("Rename…", #selector(renameLayout(_:)), value: layout.id),
                    item("Delete…", #selector(deleteLayout(_:)), value: layout.id)
                ])
            }))
        }
        menu.addItem(.separator())
        menu.addItem(item("Window Layout Guide…", #selector(showGuide(_:))))
        menu.addItem(item("Quit " + name, #selector(quit(_:))))
    }

    @objc private func showClipboard(_ sender: Any?) { clipboardPicker.show() }

    @objc private func arrangeEvenly(_ sender: Any?) {
        guard requireAccess() else { return }
        do {
            let result = try engine.arrangeEvenly()
            guard result.placed + result.limited + result.skipped > 0 else {
                toast("No resizable windows found on this desktop.")
                return
            }
            var message = "Tiled " + countText(result.placed)
            if result.limited > 0 { message += " · " + countText(result.limited) + " constrained by the app" }
            if result.skipped > 0 { message += " · " + String(result.skipped) + " skipped" }
            toast(message)
        } catch { toast(error.localizedDescription) }
    }

    @objc private func quit(_ sender: Any?) { NSApp.terminate(nil) }

    @objc private func snapFromMenu(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let position = SnapPosition(rawValue: value) else { return }
        snap(position)
    }

    @objc private func pickRegion(_ sender: Any?) {
        guard requireAccess() else { return }
        grid.show { [weak self] rect in
            guard let self else { return }
            do { try self.engine.snapRegion(rect) } catch { self.toast(error.localizedDescription) }
        }
    }

    private func requireAccess() -> Bool {
        guard engine.trusted(prompt: false) else {
            toast("Window control needs Accessibility. Choose Enable Accessibility in the menu.")
            return false
        }
        return true
    }

    private func snap(_ position: SnapPosition, directional: Bool = false) {
        guard requireAccess() else { return }
        do { try engine.snap(position, directional: directional) } catch { toast(error.localizedDescription) }
    }

    private func countText(_ count: Int) -> String { "\(count) window" + (count == 1 ? "" : "s") }

    private func availableLibrary() -> LayoutLibrary? {
        if library == nil {
            toast("Couldn’t open the saved layouts. " + (libraryLoadError ?? "Try reopening the app."))
        }
        return library
    }

    private func captureWindows() -> [SavedWindow]? {
        guard requireAccess() else { return nil }
        let windows = engine.capture()
        guard !windows.isEmpty else {
            toast("No movable windows found. Open an app window and try again.")
            return nil
        }
        return windows
    }

    private func commit(_ replacement: [NamedLayout], success: String) {
        do {
            guard var current = availableLibrary() else { return }
            try current.write(replacement)
            library = current
            toast(success)
        } catch {
            toast("Couldn’t save the change. " + error.localizedDescription)
        }
    }

    @objc private func saveCurrent(_ sender: Any?) {
        guard let library = availableLibrary(), let windows = captureWindows() else { return }
        guard let selection = editLayout(name: "", windows: windows, excluding: nil) else { return }
        let layout = NamedLayout(id: UUID(), name: selection.name, windows: selection.windows)
        commit(library.layouts + [layout], success: "Saved “" + selection.name + "”")
    }

    private func selectedLayout(_ sender: NSMenuItem) -> NamedLayout? {
        guard let id = sender.representedObject as? UUID else { return nil }
        return library?.layouts.first { $0.id == id }
    }

    @objc private func applyLayout(_ sender: NSMenuItem) {
        guard let layout = selectedLayout(sender), requireAccess() else { return }
        let result = engine.apply(layout.windows)
        var message = "“" + layout.name + "” · " + countText(result.applied) + " placed"
        if result.skipped > 0 { message += ", \(result.skipped) unavailable" }
        toast(message)
    }

    @objc private func renameLayout(_ sender: NSMenuItem) {
        guard let layout = selectedLayout(sender), var layouts = library?.layouts,
              let index = layouts.firstIndex(where: { $0.id == layout.id }),
              let name = askName(initial: layout.name, title: "Rename Layout",
                                 message: "Choose a new name for this workspace.", button: "Rename",
                                 excluding: layout.id) else { return }
        layouts[index].name = name
        commit(layouts, success: "Renamed to “" + name + "”")
    }

    @objc private func updateLayout(_ sender: NSMenuItem) {
        guard let layout = selectedLayout(sender), var layouts = library?.layouts,
              let index = layouts.firstIndex(where: { $0.id == layout.id }),
              let windows = captureWindows() else { return }
        guard let selection = editLayout(name: layout.name, windows: windows, excluding: layout.id) else { return }
        layouts[index].name = selection.name
        layouts[index].windows = selection.windows
        commit(layouts, success: "Updated “" + selection.name + "”")
    }

    @objc private func deleteLayout(_ sender: NSMenuItem) {
        guard let layout = selectedLayout(sender), let library,
              confirm(title: "Delete “" + layout.name + "”?", message: "This removes the saved layout from this Mac.",
                      action: "Delete", destructive: true) else { return }
        commit(library.layouts.filter { $0.id != layout.id }, success: "Layout deleted")
    }

    private func editLayout(name: String, windows: [SavedWindow], excluding id: UUID?) -> (name: String, windows: [SavedWindow])? {
        let alert = NSAlert()
        alert.messageText = id == nil ? "Save Current Layout" : "Update Workspace Layout"
        alert.informativeText = "Choose the windows to include in this arrangement."
        let field = NSTextField(string: name)
        field.placeholderString = "Layout name"
        field.setAccessibilityLabel("Layout name")
        let width: CGFloat = 350
        let rowHeight: CGFloat = 25
        let height = rowHeight * CGFloat(windows.count)
        let document = NSView(frame: NSRect(x: 0, y: 0, width: width - 22, height: height))
        let choices = windows.enumerated().map { index, window in
            let app = NSRunningApplication.runningApplications(withBundleIdentifier: window.bundleID).first?.localizedName ?? window.bundleID
            let caption = app + " · " + (window.title.isEmpty ? "Window " + String(window.ordinal + 1) : window.title)
            let choice = NSButton(checkboxWithTitle: caption, target: nil, action: nil)
            choice.state = .on
            choice.toolTip = caption
            choice.cell?.lineBreakMode = .byTruncatingTail
            choice.frame = NSRect(x: 3, y: height - CGFloat(index + 1) * rowHeight, width: width - 28, height: rowHeight)
            document.addSubview(choice)
            return choice
        }
        let scroll = NSScrollView()
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .bezelBorder
        scroll.setAccessibilityLabel("Windows to include")
        scroll.heightAnchor.constraint(equalToConstant: min(178, height + 4)).isActive = true
        scroll.widthAnchor.constraint(equalToConstant: width).isActive = true
        let stack = NSStackView(views: [field, scroll])
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 8
        stack.setFrameSize(stack.fittingSize)
        alert.accessoryView = stack
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: id == nil ? "Save" : "Update")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        document.scroll(NSPoint(x: 0, y: max(0, height - 174)))
        while run(alert) == .alertFirstButtonReturn {
            let proposed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let selected = zip(windows, choices).filter { $0.1.state == .on }.map { $0.0 }
            if proposed.isEmpty {
                alert.informativeText = "Enter a name for this layout."
            } else if selected.isEmpty {
                alert.informativeText = "Select at least one window."
            } else if nameExists(proposed, excluding: id) {
                alert.informativeText = "That name is already in use. Enter a different name."
            } else {
                return (proposed, selected)
            }
        }
        return nil
    }

    private func nameExists(_ proposed: String, excluding id: UUID?) -> Bool {
        library?.layouts.contains { $0.id != id && $0.name.localizedCaseInsensitiveCompare(proposed) == .orderedSame } == true
    }

    private func confirm(title: String, message: String, action: String, destructive: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: action).hasDestructiveAction = destructive
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        return run(alert) == .alertFirstButtonReturn
    }

    private func askName(initial: String, title: String, message: String, button: String, excluding id: UUID?) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = initial
        field.placeholderString = "e.g. Writing"
        field.setAccessibilityLabel("Layout name")
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        while run(alert) == .alertFirstButtonReturn {
            let proposed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if proposed.isEmpty {
                alert.informativeText = "Enter a name for this layout."
            } else if nameExists(proposed, excluding: id) {
                alert.informativeText = "That name is already in use. Enter a different name."
            } else {
                return proposed
            }
        }
        return nil
    }

    private func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        let result = alert.runModal()
        if let previous, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previous.activate(options: [])
        }
        return result
    }

    @objc private func enableAccess(_ sender: Any?) {
        guard !engine.trusted(prompt: false) else { refreshAccess(); return }
        if !UserDefaults.standard.bool(forKey: "requestedAccessibilityForSignedBuild") {
            UserDefaults.standard.set(true, forKey: "requestedAccessibilityForSignedBuild")
            _ = engine.trusted(prompt: true)
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        refreshAccess()
    }

    private func refreshAccess() {
        let granted = engine.trusted(prompt: false)
        permissionLabel?.stringValue = granted ? "Accessibility access is enabled." : "For window control, enable the copy in " + Bundle.main.bundleURL.deletingLastPathComponent().path + ". If an older copy is already enabled, remove its entry and add this app."
        permissionButton?.isHidden = granted
    }

    private func body(_ text: String, width: CGFloat) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 13)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = width
        label.widthAnchor.constraint(equalToConstant: width).isActive = true
        return label
    }

    @objc private func showGuide(_ sender: Any?) {
        if guide == nil {
            let width: CGFloat = 344
            let stack = NSStackView()
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 12
            stack.edgeInsets = NSEdgeInsets(top: 26, left: 28, bottom: 26, right: 28)
            let symbol = NSImageView(image: NSImage(systemSymbolName: "rectangle.split.2x1",
                                                     accessibilityDescription: nil) ?? NSImage())
            symbol.symbolConfiguration = .init(pointSize: 32, weight: .medium)
            symbol.contentTintColor = .controlAccentColor
            stack.addArrangedSubview(symbol)
            let heading = NSTextField(labelWithString: name)
            heading.font = .systemFont(ofSize: 25, weight: .semibold)
            stack.addArrangedSubview(heading)
            stack.addArrangedSubview(body("Choose Arrange All Windows Evenly from the split-window menu to tile your desktop. Each display gets its own layout.", width: width))
            if !unavailableShortcuts.contains("⌃⌥⌘Space") {
                stack.addArrangedSubview(body("Open the menu from the keyboard with Control–Option–Command–Space.", width: width))
            }
            let subheading = NSTextField(labelWithString: "Save a workspace")
            subheading.font = .boldSystemFont(ofSize: 14)
            stack.addArrangedSubview(subheading)
            stack.setCustomSpacing(4, after: subheading)
            stack.addArrangedSubview(body("Arrange your windows, then choose Save Current Layout. Click its name in the menu to place those windows again.", width: width))
            let openHistory = NSButton(title: "Open Clipboard History", target: self, action: #selector(showClipboard(_:)))
            if !unavailableShortcuts.contains("⇧⌘V") {
                openHistory.keyEquivalent = "v"
                openHistory.keyEquivalentModifierMask = [.command, .shift]
                openHistory.toolTip = "Command–Shift–V"
            }
            stack.addArrangedSubview(openHistory)
            let label = body("", width: width)
            permissionLabel = label
            stack.addArrangedSubview(label)
            let access = NSButton(title: "Open Accessibility Settings…", target: self, action: #selector(enableAccess(_:)))
            permissionButton = access
            stack.addArrangedSubview(access)
            if !unavailableShortcuts.isEmpty {
                stack.addArrangedSubview(body("Shortcut already in use or unavailable: " + unavailableShortcuts.joined(separator: ", ") + ". These actions are available in the menu.", width: width))
            }
            refreshAccess()
            let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow],
                                backing: .buffered, defer: false)
            panel.title = "Window Layout Guide"
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.contentView = stack
            panel.setContentSize(stack.fittingSize)
            panel.center()
            guide = panel
        }
        refreshAccess()
        accessRefresh?.invalidate()
        accessRefresh = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self, self.guide?.isVisible == true else { timer.invalidate(); return }
            self.refreshAccess()
        }
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        if guide?.isMiniaturized == true { guide?.deminiaturize(nil) }
        guide?.makeKeyAndOrderFront(nil)
    }

    private func toast(_ text: String) {
        dismissNotice?.cancel()
        notice?.orderOut(nil)
        let width = min(380, max(190, (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width + 4))
        let label = body(text, width: width)
        label.textColor = .labelColor
        label.alignment = .center
        let stack = NSStackView(views: [label])
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 18, bottom: 12, right: 18)
        stack.wantsLayer = true
        stack.layer?.cornerRadius = 12
        stack.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = stack
        panel.setContentSize(stack.fittingSize)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let bounds = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: bounds.midX - panel.frame.width / 2, y: bounds.minY + 48))
        }
        panel.orderFrontRegardless()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        notice = panel
        let job = DispatchWorkItem { [weak self] in self?.notice?.orderOut(nil) }
        dismissNotice = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: job)
    }
}
