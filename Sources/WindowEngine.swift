import AppKit
import ApplicationServices

enum SnapPosition: String, CaseIterable {
    case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case maximize, center, previousDisplay, nextDisplay, restore

    var title: String {
        switch self {
        case .left: return "Left Half"
        case .right: return "Right Half"
        case .top: return "Top Half"
        case .bottom: return "Bottom Half"
        case .topLeft: return "Top Left Quarter"
        case .topRight: return "Top Right Quarter"
        case .bottomLeft: return "Bottom Left Quarter"
        case .bottomRight: return "Bottom Right Quarter"
        case .leftThird: return "Left Third"
        case .centerThird: return "Center Third"
        case .rightThird: return "Right Third"
        case .leftTwoThirds: return "Left Two Thirds"
        case .rightTwoThirds: return "Right Two Thirds"
        case .maximize: return "Maximize"
        case .center: return "Center"
        case .previousDisplay: return "Previous Display"
        case .nextDisplay: return "Next Display"
        case .restore: return "Restore"
        }
    }
}

// All geometry here uses Accessibility coordinates: the origin is at the top left.
enum WindowGeometry {
    static func matches(_ frame: CGRect, _ target: CGRect) -> Bool {
        abs(frame.minX - target.minX) <= 1 && abs(frame.minY - target.minY) <= 1 &&
            sizesMatch(frame.size, target.size)
    }

    static func sizesMatch(_ size: CGSize, _ target: CGSize) -> Bool {
        abs(size.width - target.width) <= 1 && abs(size.height - target.height) <= 1
    }

    static func resizeOrigin(from current: CGRect, to target: CGRect, in area: CGRect) -> CGPoint {
        if area.contains(CGRect(origin: current.origin, size: target.size)) {
            return current.origin
        }
        // Start the resize where there is room for both frames. A right-edge move
        // before resizing can leave insufficient space for apps that enforce screen bounds.
        let rightmost = area.maxX - max(current.width, target.width)
        let bottommost = area.maxY - max(current.height, target.height)
        return CGPoint(x: max(area.minX, min(rightmost, target.minX)),
                       y: max(area.minY, min(bottommost, target.minY)))
    }

    static func directionalPosition(for arrow: SnapPosition, in area: CGRect, current: CGRect) -> SnapPosition {
        let positions: [SnapPosition] = [.left, .right, .top, .bottom, .topLeft, .topRight, .bottomLeft, .bottomRight]
        let snapped = positions.first { position in
            guard let tile = frame(for: position, in: area, current: current) else { return false }
            return matches(current, tile)
        }
        switch (arrow, snapped) {
        case (.left, .top), (.left, .topLeft), (.left, .topRight): return .topLeft
        case (.left, .bottom), (.left, .bottomLeft), (.left, .bottomRight): return .bottomLeft
        case (.right, .top), (.right, .topLeft), (.right, .topRight): return .topRight
        case (.right, .bottom), (.right, .bottomLeft), (.right, .bottomRight): return .bottomRight
        case (.top, .left), (.top, .topLeft), (.top, .bottomLeft): return .topLeft
        case (.top, .right), (.top, .topRight), (.top, .bottomRight): return .topRight
        case (.bottom, .left), (.bottom, .topLeft), (.bottom, .bottomLeft): return .bottomLeft
        case (.bottom, .right), (.bottom, .topRight), (.bottom, .bottomRight): return .bottomRight
        default: return arrow
        }
    }

    static func frame(for position: SnapPosition, in workArea: CGRect, current: CGRect) -> CGRect? {
        let fractions: (CGFloat, CGFloat, CGFloat, CGFloat)
        switch position {
        case .left: fractions = (0, 0, 0.5, 1)
        case .right: fractions = (0.5, 0, 1, 1)
        case .top: fractions = (0, 0, 1, 0.5)
        case .bottom: fractions = (0, 0.5, 1, 1)
        case .topLeft: fractions = (0, 0, 0.5, 0.5)
        case .topRight: fractions = (0.5, 0, 1, 0.5)
        case .bottomLeft: fractions = (0, 0.5, 0.5, 1)
        case .bottomRight: fractions = (0.5, 0.5, 1, 1)
        case .leftThird: fractions = (0, 0, 1/3, 1)
        case .centerThird: fractions = (1/3, 0, 2/3, 1)
        case .rightThird: fractions = (2/3, 0, 1, 1)
        case .leftTwoThirds: fractions = (0, 0, 2/3, 1)
        case .rightTwoThirds: fractions = (1/3, 0, 1, 1)
        case .maximize: return workArea
        case .center:
            let size = CGSize(width: min(current.width, workArea.width), height: min(current.height, workArea.height))
            return CGRect(x: (workArea.midX - size.width/2).rounded(),
                          y: (workArea.midY - size.height/2).rounded(), width: size.width, height: size.height)
        case .previousDisplay, .nextDisplay, .restore: return nil
        }
        let x = (workArea.width * fractions.0).rounded()
        let y = (workArea.height * fractions.1).rounded()
        return CGRect(x: workArea.minX + x, y: workArea.minY + y,
                      width: (workArea.width * fractions.2).rounded() - x,
                      height: (workArea.height * fractions.3).rounded() - y)
    }

    static func evenTiles(count: Int, in area: CGRect) -> [CGRect] {
        guard count > 0, area.width > 0, area.height > 0 else { return [] }
        // Prefer rows whose least square tile is still usable. A shorter row gets
        // less height, so its windows occupy the same area as every other tile.
        var bestRows = 1
        var bestShape = CGFloat.infinity
        for rows in 1...count {
            let short = count / rows
            let long = short + (count % rows == 0 ? 0 : 1)
            func aspect(_ columns: Int) -> CGFloat {
                let width = area.width / CGFloat(columns)
                let height = area.height * CGFloat(columns) / CGFloat(count)
                return max(width / height, height / width)
            }
            let shape = max(aspect(short), aspect(long))
            if shape < bestShape {
                bestRows = rows
                bestShape = shape
            }
        }
        var tiles: [CGRect] = []
        for row in 0..<bestRows {
            let columns = count / bestRows + (row < count % bestRows ? 1 : 0)
            let top = (area.height * CGFloat(tiles.count) / CGFloat(count)).rounded()
            let bottom = (area.height * CGFloat(tiles.count + columns) / CGFloat(count)).rounded()
            for col in 0..<columns {
                let left = (area.width * CGFloat(col) / CGFloat(columns)).rounded()
                let right = (area.width * CGFloat(col + 1) / CGFloat(columns)).rounded()
                tiles.append(CGRect(x: area.minX + left, y: area.minY + top,
                                    width: right - left, height: bottom - top))
            }
        }
        return tiles
    }

    static func relative(_ frame: CGRect, to area: CGRect) -> CGRect {
        CGRect(x: (frame.minX-area.minX)/area.width, y: (frame.minY-area.minY)/area.height,
               width: frame.width/area.width, height: frame.height/area.height)
    }

    static func project(_ relative: CGRect, into area: CGRect) -> CGRect? {
        guard [relative.origin.x, relative.origin.y, relative.size.width, relative.size.height].allSatisfy({ $0.isFinite }),
              relative.size.width > 0, relative.size.height > 0 else { return nil }
        let w = min(area.width, max(1, (area.width * relative.width).rounded()))
        let h = min(area.height, max(1, (area.height * relative.height).rounded()))
        return CGRect(x: area.minX + min(area.width-w, max(0, (area.width * relative.origin.x).rounded())),
                      y: area.minY + min(area.height-h, max(0, (area.height * relative.origin.y).rounded())), width: w, height: h)
    }
}

struct SavedWindow: Codable {
    let bundleID: String
    let title: String
    let ordinal: Int
    let displayID: String
    let relativeFrame: CGRect
}

private struct EngineError: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

private struct Monitor {
    let id: String
    let workArea: CGRect
    let primary: Bool

    static func connected() -> [Monitor] {
        let primaryID = CGMainDisplayID()
        let primaryHeight = CGDisplayBounds(primaryID).height
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let display = CGDirectDisplayID(number.uint32Value)
            let visible = screen.visibleFrame
            guard visible.width > 0, visible.height > 0 else { return nil }
            let id = CGDisplayCreateUUIDFromDisplayID(display).map {
                CFUUIDCreateString(nil, $0.takeRetainedValue()) as String
            } ?? String(display)
            return Monitor(id: id, workArea: CGRect(x: visible.minX, y: primaryHeight-visible.maxY,
                                                     width: visible.width, height: visible.height), primary: display == primaryID)
        }.sorted { ($0.workArea.minX, $0.workArea.minY) < ($1.workArea.minX, $1.workArea.minY) }
    }

    static func index(for window: CGRect, in monitors: [Monitor]) -> Int? {
        func score(_ monitor: Monitor) -> (CGFloat, CGFloat) {
            let intersection = monitor.workArea.intersection(window)
            let area = intersection.isNull ? 0 : intersection.width * intersection.height
            let dx = monitor.workArea.midX-window.midX, dy = monitor.workArea.midY-window.midY
            return (area, -(dx*dx + dy*dy))
        }
        return monitors.indices.max { score(monitors[$0]) < score(monitors[$1]) }
    }
}

final class WindowEngine {
    private var previousFrames: [(window: AXUIElement, frame: CGRect)] = []
    private var lastApp: NSRunningApplication?
    private var activationObserver: NSObjectProtocol?
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private let onlyPID: pid_t?
    private let messagingTimeout: Float = 0.5

    init(onlyPID: pid_t? = nil) {
        self.onlyPID = onlyPID
        guard onlyPID == nil else { return }
        let workspace = NSWorkspace.shared
        remember(workspace.frontmostApplication)
        activationObserver = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notice in
            self?.remember(notice.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
    }

    deinit {
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
    }

    private func remember(_ app: NSRunningApplication?) {
        if let app, app.processIdentifier != ownPID, app.activationPolicy == .regular { lastApp = app }
    }

    func trusted(prompt: Bool) -> Bool {
        if !prompt { return AXIsProcessTrusted() }
        return AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    private func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }

    private func child(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let result = value(element, attribute), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        let element = result as! AXUIElement
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        return element
    }

    private func settable(_ window: AXUIElement, _ attribute: String) -> Bool {
        var result = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(window, attribute as CFString, &result) == .success && result.boolValue
    }

    private func frame(_ window: AXUIElement) -> CGRect? {
        guard let position = value(window, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = value(window, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s),
              s.width > 0, s.height > 0 else { return nil }
        return CGRect(origin: p, size: s)
    }

    private func targetApplication() throws -> NSRunningApplication {
        if let onlyPID {
            guard let app = NSRunningApplication(processIdentifier: onlyPID), !app.isTerminated else {
                throw EngineError("The test application is unavailable.")
            }
            return app
        }
        remember(NSWorkspace.shared.frontmostApplication)
        if lastApp == nil || lastApp?.isTerminated == true {
            // On first launch the menu or welcome panel may already be frontmost.
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] ?? []
            for row in rows where row[kCGWindowLayer as String] as? Int == 0 {
                guard let pid = row[kCGWindowOwnerPID as String] as? Int32, pid != ownPID,
                      let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { continue }
                remember(app)
                break
            }
        }
        guard let app = lastApp, !app.isTerminated else { throw EngineError("Focus an application window first.") }
        return app
    }

    private func appElement(_ app: NSRunningApplication) -> AXUIElement {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        return element
    }

    private func focusedWindow() throws -> AXUIElement {
        let app = try targetApplication()
        let element = appElement(app)
        guard let window = child(element, kAXFocusedWindowAttribute) ?? child(element, kAXMainWindowAttribute) else {
            throw EngineError("Focus a window in \(app.localizedName ?? "the application") first.")
        }
        guard value(window, "AXFullScreen") as? Bool != true else {
            throw EngineError("Exit full screen before arranging this window.")
        }
        return window
    }

    private func forget(_ window: AXUIElement) { previousFrames.removeAll { CFEqual($0.window, window) } }

    @discardableResult
    private func move(_ window: AXUIElement, from before: CGRect, to target: CGRect, in monitors: [Monitor],
                      requireExact: Bool = false) throws -> CGRect {
        if WindowGeometry.matches(before, target) { return before }
        let resize = !WindowGeometry.sizesMatch(before.size, target.size)
        guard settable(window, kAXPositionAttribute), !resize || settable(window, kAXSizeAttribute) else {
            throw EngineError("This application does not allow that window to move or resize.")
        }
        func writePoint(_ point: CGPoint) -> AXError {
            var point = point
            guard let boxed = AXValueCreate(.cgPoint, &point) else { return .illegalArgument }
            return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, boxed)
        }
        func writeSize(_ size: CGSize) -> AXError {
            var size = size
            guard let boxed = AXValueCreate(.cgSize, &size) else { return .illegalArgument }
            return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, boxed)
        }
        func place(from current: CGRect, to desired: CGRect) -> Bool {
            if !WindowGeometry.sizesMatch(current.size, desired.size) {
                let area = Monitor.index(for: desired, in: monitors).map { monitors[$0].workArea }
                let staging = area.map { WindowGeometry.resizeOrigin(from: current, to: desired, in: $0) } ?? current.origin
                if staging != current.origin && writePoint(staging) != .success { return false }
                guard writeSize(desired.size) == .success else { return false }
            }
            return writePoint(desired.origin) == .success
        }

        var actual = before
        var accepted = false
        for _ in 0..<2 {
            accepted = place(from: actual, to: target)
            guard let observed = frame(window) else { accepted = false; break }
            actual = observed
            if WindowGeometry.matches(actual, target) { accepted = true; break }
        }
        let exact = WindowGeometry.matches(actual, target)
        let movedWithoutResizing = !exact && resize && WindowGeometry.sizesMatch(before.size, actual.size)
        if !accepted || movedWithoutResizing || (requireExact && !exact) {
            _ = place(from: frame(window) ?? actual, to: before)
            throw EngineError(resize ? "This app couldn’t resize the window to fit that position."
                                     : "This app couldn’t move the window to that position.")
        }
        forget(window)
        previousFrames.append((window, before))
        if previousFrames.count > 200 { previousFrames.removeFirst() }
        return actual
    }

    func snap(_ position: SnapPosition, directional: Bool = false) throws {
        guard trusted(prompt: false) else { throw EngineError("Allow Accessibility access in System Settings to arrange windows.") }
        let window = try focusedWindow()
        guard let current = frame(window) else { throw EngineError("The focused window has no readable frame.") }
        let monitors = Monitor.connected()
        if position == .restore {
            guard let saved = previousFrames.last(where: { CFEqual($0.window, window) }) else {
                throw EngineError("There is no previous position for this window.")
            }
            try move(window, from: current, to: saved.frame, in: monitors, requireExact: true)
            forget(window)
            return
        }
        guard let index = Monitor.index(for: current, in: monitors) else { throw EngineError("No display is available.") }
        let area = monitors[index].workArea
        let resolved = directional
            ? WindowGeometry.directionalPosition(for: position, in: area, current: current)
            : position
        if let target = WindowGeometry.frame(for: resolved, in: area, current: current) {
            try move(window, from: current, to: target, in: monitors, requireExact: true)
        } else {
            guard monitors.count > 1 else { throw EngineError("Connect a second display to use this command.") }
            let next = (index + monitors.count + (position == .nextDisplay ? 1 : -1)) % monitors.count
            if let target = WindowGeometry.project(WindowGeometry.relative(current, to: area), into: monitors[next].workArea) {
                try move(window, from: current, to: target, in: monitors, requireExact: true)
            }
        }
    }

    func snapRegion(_ region: CGRect) throws {
        guard trusted(prompt: false) else { throw EngineError("Allow Accessibility access in System Settings to arrange windows.") }
        let window = try focusedWindow()
        guard let current = frame(window) else { throw EngineError("The focused window has no readable frame.") }
        let monitors = Monitor.connected()
        guard let index = Monitor.index(for: current, in: monitors),
              region.origin.x >= 0, region.origin.y >= 0, region.maxX <= 1.000001, region.maxY <= 1.000001,
              let target = WindowGeometry.project(region, into: monitors[index].workArea) else {
            throw EngineError("Select a region inside the display.")
        }
        try move(window, from: current, to: target, in: monitors, requireExact: true)
    }

    private struct Candidate {
        let element: AXUIElement
        let frame: CGRect
        let title: String
    }

    // Quartz supplies visible owner PIDs and bounds without window titles or Screen Recording access.
    private func visibleBounds() -> [pid_t: [CGRect]] {
        let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        var byPID: [pid_t: [CGRect]] = [:]
        for entry in entries {
            guard let pid = entry[kCGWindowOwnerPID as String] as? Int32, pid != ownPID,
                  onlyPID == nil || pid == onlyPID,
                  entry[kCGWindowLayer as String] as? Int == 0,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
            byPID[pid, default: []].append(rect)
        }
        return byPID
    }

    private func candidates(app: NSRunningApplication, visible: [CGRect]) -> [Candidate] {
        guard !visible.isEmpty, !app.isHidden, app.activationPolicy == .regular else { return [] }
        let element = appElement(app)
        guard let windows = value(element, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        return windows.compactMap { window in
            AXUIElementSetMessagingTimeout(window, messagingTimeout)
            guard value(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                  value(window, kAXMinimizedAttribute) as? Bool != true,
                  value(window, "AXFullScreen") as? Bool != true,
                  let frame = frame(window), visible.contains(where: {
                      abs($0.minX-frame.minX) < 2 && abs($0.minY-frame.minY) < 2 &&
                      abs($0.width-frame.width) < 2 && abs($0.height-frame.height) < 2
                  }), settable(window, kAXPositionAttribute), settable(window, kAXSizeAttribute) else { return nil }
            return Candidate(element: window, frame: frame, title: value(window, kAXTitleAttribute) as? String ?? "")
        }
    }

    private func openWindows() -> [String: [Candidate]] {
        let visible = visibleBounds()
        var result: [String: [Candidate]] = [:]
        let applications: [NSRunningApplication]
        if let onlyPID {
            applications = NSRunningApplication(processIdentifier: onlyPID).map { [$0] } ?? []
        } else {
            applications = NSWorkspace.shared.runningApplications.sorted { $0.processIdentifier < $1.processIdentifier }
        }
        for app in applications {
            guard let bundle = app.bundleIdentifier, let frames = visible[app.processIdentifier] else { continue }
            result[bundle, default: []] += candidates(app: app, visible: frames)
        }
        return result
    }

    func arrangeEvenly() throws -> (placed: Int, limited: Int, skipped: Int) {
        guard trusted(prompt: false) else { throw EngineError("Allow Accessibility access to arrange windows.") }
        let monitors = Monitor.connected()
        guard !monitors.isEmpty else { throw EngineError("No display is available.") }
        var byDisplay = Array(repeating: [Candidate](), count: monitors.count)
        let apps = openWindows()
        for bundle in apps.keys.sorted() {
            for window in apps[bundle] ?? [] {
                if let index = Monitor.index(for: window.frame, in: monitors) {
                    byDisplay[index].append(window)
                }
            }
        }
        var placed = 0, limited = 0, skipped = 0
        for (index, windows) in byDisplay.enumerated() {
            let ordered = windows.sorted {
                ($0.frame.minY, $0.frame.minX, $0.title) < ($1.frame.minY, $1.frame.minX, $1.title)
            }
            let tiles = WindowGeometry.evenTiles(count: ordered.count, in: monitors[index].workArea)
            for (window, tile) in zip(ordered, tiles) {
                do {
                    let actual = try move(window.element, from: window.frame, to: tile, in: monitors)
                    if WindowGeometry.matches(actual, tile) { placed += 1 }
                    else { limited += 1 }
                } catch { skipped += 1 }
            }
        }
        return (placed, limited, skipped)
    }

    func capture() -> [SavedWindow] {
        guard trusted(prompt: false) else { return [] }
        let monitors = Monitor.connected(), apps = openWindows()
        return apps.keys.sorted().flatMap { bundle in
            (apps[bundle] ?? []).enumerated().compactMap { ordinal, candidate in
                guard let i = Monitor.index(for: candidate.frame, in: monitors) else { return nil }
                return SavedWindow(bundleID: bundle, title: candidate.title, ordinal: ordinal, displayID: monitors[i].id,
                                   relativeFrame: WindowGeometry.relative(candidate.frame, to: monitors[i].workArea))
            }
        }
    }

    func apply(_ windows: [SavedWindow]) -> (applied: Int, skipped: Int) {
        guard trusted(prompt: false) else { return (0, windows.count) }
        let monitors = Monitor.connected(), apps = openWindows()
        var applied = 0
        for (bundle, group) in Dictionary(grouping: windows, by: \.bundleID) {
            guard let candidates = apps[bundle] else { continue }
            var available = Set(candidates.indices), assignments: [Int: Int] = [:]
            // Reserve exact title matches before ordinal fallback can consume another document's window.
            for (i, saved) in group.enumerated() where !saved.title.isEmpty {
                let matches = available.filter { candidates[$0].title == saved.title }
                if let j = matches.contains(saved.ordinal) ? saved.ordinal : matches.min() {
                    assignments[i] = j
                    available.remove(j)
                }
            }
            for (i, saved) in group.enumerated() {
                let j: Int
                if let exact = assignments[i] { j = exact }
                else if available.remove(saved.ordinal) != nil { j = saved.ordinal }
                else { continue }
                guard let monitor = monitors.first(where: { $0.id == saved.displayID }) ?? monitors.first(where: \.primary),
                      let target = WindowGeometry.project(saved.relativeFrame, into: monitor.workArea) else { continue }
                do {
                    try move(candidates[j].element, from: candidates[j].frame, to: target, in: monitors)
                    applied += 1
                } catch { continue }
            }
        }
        return (applied, windows.count-applied)
    }
}
