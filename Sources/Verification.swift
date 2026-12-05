import AppKit
import ApplicationServices

enum WindowVerification {
    private struct VerificationFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func run(arguments: [String]) -> Int32 {
        do {
            let options = Array(arguments.dropFirst())
            if options == ["--clipboard-test"] {
                try verifyClipboard()
                print("Passed clipboard retention, restart, text and image restore, private markers, and clear.")
                return 0
            }
            if options == ["--live-test"] {
                guard AXIsProcessTrusted() else {
                    print("Live verification skipped. Accessibility access is required; no test window was opened.")
                    return 77
                }
                try verifyLivePlacement(windowCount: 1)
                try verifyLivePlacement(windowCount: 3)
                try verifyLivePlacement(windowCount: 1, constrained: true)
                print("Passed live capture, all snap positions and arrow transitions, constrained resize rollback, grid placement, even tiling of three windows, restore, and saved-layout application.")
                return 0
            }
            if options.count == 2, options[0] == "--fixture-window" {
                return runFixture(token: options[1])
            }
            guard options == ["--self-test"] else {
                FileHandle.standardError.write(Data("Supported verification commands: --self-test and --live-test\n".utf8))
                return 2
            }
            try verifyGeometry()
            try verifyPersistence()
            print("Passed window placement and saved-layout verification.")
            return 0
        } catch {
            FileHandle.standardError.write(Data("Verification failed: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    private static func require(
        _ condition: @autoclosure () -> Bool,
        _ message: @autoclosure () -> String
    ) throws {
        guard condition() else { throw VerificationFailure(message: message()) }
    }

    private static let arrows: [SnapPosition] = [.left, .right, .top, .bottom]
    // Outcomes are in left, right, up, down order for each starting placement.
    private static let arrowCases: [(start: SnapPosition, expected: [SnapPosition])] = [
        (.maximize, [.left, .right, .top, .bottom]),
        (.left, [.left, .right, .topLeft, .bottomLeft]),
        (.right, [.left, .right, .topRight, .bottomRight]),
        (.top, [.topLeft, .topRight, .top, .bottom]),
        (.bottom, [.bottomLeft, .bottomRight, .top, .bottom]),
        (.topLeft, [.topLeft, .topRight, .topLeft, .bottomLeft]),
        (.topRight, [.topLeft, .topRight, .topRight, .bottomRight]),
        (.bottomLeft, [.bottomLeft, .bottomRight, .topLeft, .bottomLeft]),
        (.bottomRight, [.bottomLeft, .bottomRight, .topRight, .bottomRight])
    ]

    private static func verifyClipboard() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try ClipStore(directory: dir)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for i in 0..<51 {
            board.clearContents()
            board.setString("Sample " + String(i), forType: .string)
            guard let item = ClipPayload.read(board) else { throw VerificationFailure(message: "Text read failed.") }
            try store.add(item)
        }
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.bitmapData?.initialize(repeating: 0xaa, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        let png = bitmap.representation(using: .png, properties: [:])!
        board.clearContents()
        let tiff = bitmap.representation(using: .tiff, properties: [:])!
        for (type, data, expectedType) in [(NSPasteboard.PasteboardType.tiff, tiff, NSPasteboard.PasteboardType.tiff),
                                          (NSPasteboard.PasteboardType("image/png"), png, .png)] {
            board.clearContents()
            board.setString("Alternative text", forType: .string)
            board.setData(data, forType: type)
            guard let clip = ClipPayload.read(board), clip.type == expectedType, clip.thumbnail != nil,
                  clip.data == data else { throw VerificationFailure(message: "Clipped picture capture failed.") }
        }
        board.clearContents()
        board.setData(png, forType: .png)
        guard let picture = ClipPayload.read(board), picture.thumbnail != nil else {
            throw VerificationFailure(message: "PNG preview failed.")
        }
        try store.add(picture)
        let reloaded = try ClipStore(directory: dir)
        try require(reloaded.entries.count == 50 && reloaded.entries.last?.caption == "Sample 2", "FIFO limit or restart failed.")
        let textRestored = try reloaded.restore(reloaded.entries[1].id, to: board)
        try require(textRestored && board.string(forType: .string) == "Sample 50", "Text restore failed.")
        let imageRestored = try reloaded.restore(reloaded.entries[0].id, to: board)
        try require(imageRestored && board.data(forType: .png) == png, "Image bytes changed.")
        try require(board.data(forType: .tiff) != nil, "Image compatibility representation missing.")
        try require(ClipPayload.read(board) == nil, "Restored item recorded twice.")
        for marker in ClipPayload.privateTypes {
            board.clearContents()
            board.setString("Private test fixture", forType: .string)
            board.setString("", forType: NSPasteboard.PasteboardType(marker))
            try require(ClipPayload.read(board) == nil, "Recorded concealed or transient item.")
        }
        try reloaded.replace([])
        let remaining = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        try require(remaining == ["history.json"], "Cleared or expired payloads remained on disk.")
    }

    private static func verifyGeometry() throws {
        // The secondary display is left of and above the primary, with an odd
        // usable width/height so independent rounding could leave one-point gaps.
        let display = CGRect(x: -1537, y: -239, width: 1537, height: 955)
        let current = CGRect(x: -1330, y: 40, width: 600, height: 400)
        func tiled(_ position: SnapPosition) throws -> CGRect {
            guard let result = WindowGeometry.frame(for: position, in: display, current: current) else {
                throw VerificationFailure(message: "\(position.title) returned no frame.")
            }
            try require(display.contains(result), "\(position.title) extended outside the visible display.")
            return result
        }
        let rows: [[SnapPosition]] = [
            [.left, .right], [.leftThird, .centerThird, .rightThird],
            [.leftTwoThirds, .rightThird], [.leftThird, .rightTwoThirds]
        ]
        for row in rows {
            var leftEdge = display.minX
            for position in row {
                let rect = try tiled(position)
                try require(rect.minX == leftEdge && rect.minY == display.minY && rect.height == display.height,
                            "\(position.title) left a gap or overlapped another tile.")
                leftEdge = rect.maxX
            }
            try require(leftEdge == display.maxX, "Horizontal tiles did not cover the display.")
        }
        let left = try tiled(.left), right = try tiled(.right)
        try require(abs(left.width - right.width) <= 1, "Halves had unequal widths.")
        let thirds = try [SnapPosition.leftThird, .centerThird, .rightThird].map(tiled)
        try require(thirds.allSatisfy { abs($0.width - display.width / 3) <= 1 }, "A third had the wrong width.")

        let top = try tiled(.top), bottom = try tiled(.bottom)
        try require(top.minY == display.minY && bottom.maxY == display.maxY && top.maxY == bottom.minY &&
                    top.width == display.width && bottom.width == display.width && abs(top.height-bottom.height) <= 1,
                    "Top and bottom halves did not cover the usable height equally.")
        for (position, horizontal, vertical) in [(SnapPosition.topLeft, left, top), (.topRight, right, top),
                                                  (.bottomLeft, left, bottom), (.bottomRight, right, bottom)] {
            let quadrant = try tiled(position)
            try require(quadrant == horizontal.intersection(vertical), "\(position.title) used the wrong corner.")
        }
        let centered = try tiled(.center)
        try require(centered.size == current.size && abs(centered.midX-display.midX) <= 0.5 &&
                    abs(centered.midY-display.midY) <= 0.5, "Center changed the size or used the wrong display origin.")
        let maximized = try tiled(.maximize)
        try require(maximized == display, "Maximize used a different frame from the visible display.")

        for area in [display, CGRect(x: 137, y: -900, width: 711, height: 1201)] {
            try verifyArrowGeometry(in: area)
            try verifyResizeGeometry(in: area)
            for count in 0...31 {
                let tiles = WindowGeometry.evenTiles(count: count, in: area)
                try require(tiles.count == count, "Unexpected number of tiles.")
                var total: CGFloat = 0
                for (index, tile) in tiles.enumerated() {
                    try require(area.contains(tile) && !tile.isEmpty, "Invalid tile on display.")
                    let size = tile.width * tile.height
                    try require(abs(size - area.width * area.height / CGFloat(count)) <= tile.width + tile.height + 1,
                                "Unequal tile area beyond whole-point rounding.")
                    for other in tiles.prefix(index) {
                        try require(tile.intersection(other).isEmpty, "Overlapping tiles.")
                    }
                    total += size
                }
                if count > 0 { try require(total == area.width * area.height, "Layout left unused space.") }
            }
        }

        let relative = WindowGeometry.relative(right, to: display)
        try require(WindowGeometry.project(relative, into: display) == right, "A saved window changed after projection.")
        let small = CGRect(x: 0, y: 25, width: 800, height: 600)
        let expected = CGRect(x: 400, y: 25, width: 400, height: 600)
        try require(WindowGeometry.project(relative, into: small) == expected, "Right half did not scale for a smaller display.")
        try require(WindowGeometry.project(CGRect(x: -1, y: -2, width: 3, height: 4), into: small) == small,
                    "An oversized off-screen layout was not brought into view.")
        try require(WindowGeometry.project(.zero, into: small) == nil, "An empty saved frame was accepted.")
    }

    private static func verifyArrowGeometry(in area: CGRect) throws {
        let floating = CGRect(x: area.minX + 72, y: area.minY + 95,
                              width: area.width * 0.41, height: area.height * 0.61)
        for arrow in arrows {
            try require(WindowGeometry.directionalPosition(for: arrow, in: area, current: floating) == arrow,
                        "Arrow \(arrow.title) did not select its half from a floating window.")
        }
        for (start, expected) in arrowCases {
            guard let frame = WindowGeometry.frame(for: start, in: area, current: floating) else {
                throw VerificationFailure(message: "No starting frame for \(start.title).")
            }
            // A one-point discrepancy from AX or the window server should preserve the snap state.
            for current in [frame, frame.offsetBy(dx: 1, dy: -1)] {
                for (arrow, destination) in zip(arrows, expected) {
                    let actual = WindowGeometry.directionalPosition(for: arrow, in: area, current: current)
                    try require(actual == destination,
                                "\(start.title) plus \(arrow.title) resolved to \(actual.title), expected \(destination.title).")
                }
            }
        }
    }

    private static func verifyResizeGeometry(in area: CGRect) throws {
        let flushRight = CGRect(x: area.maxX - 250, y: area.minY + 50, width: 250, height: 200)
        guard let target = WindowGeometry.frame(for: .right, in: area, current: flushRight) else {
            throw VerificationFailure(message: "No target frame for the right-edge resize test.")
        }
        let staged = WindowGeometry.resizeOrigin(from: flushRight, to: target, in: area)
        try require(staged.x == target.minX && staged.y == target.minY &&
                    area.contains(CGRect(origin: staged, size: target.size)),
                    "Growing from the right edge did not leave room for the target rectangle.")
        let room = CGRect(origin: area.origin, size: flushRight.size)
        try require(WindowGeometry.resizeOrigin(from: room, to: target, in: area) == room.origin,
                    "A window with room to resize should stay at its current origin until after resizing.")
    }

    private static func verifyPersistence() throws {
        let records = [
            SavedWindow(bundleID: "test.editor", title: "Résumé ①", ordinal: 0, displayID: "secondary",
                        relativeFrame: CGRect(x: 0, y: 0, width: 0.5, height: 1)),
            SavedWindow(bundleID: "test.editor", title: "", ordinal: 1, displayID: "main",
                        relativeFrame: CGRect(x: 0.5, y: 0.25, width: 0.5, height: 0.75))
        ]
        let restored = try JSONDecoder().decode([SavedWindow].self, from: JSONEncoder().encode(records))
        try require(records.count == restored.count, "Saved windows disappeared after encoding.")
        for (before, after) in zip(records, restored) {
            try require(before.bundleID == after.bundleID && before.title == after.title &&
                        before.ordinal == after.ordinal && before.displayID == after.displayID &&
                        before.relativeFrame == after.relativeFrame, "A saved window lost its identity or position.")
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("window-layout-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let url = temp.appendingPathComponent("layouts.json")
        var library = try LayoutLibrary(url: url)
        let saved = NamedLayout(id: UUID(), name: "Two documents", windows: records)
        try library.write([saved])
        let reopened = try LayoutLibrary(url: url)
        try require(reopened.layouts.count == 1 && reopened.layouts[0].id == saved.id &&
                    reopened.layouts[0].name == saved.name && reopened.layouts[0].windows.count == 2,
                    "The named layout was not retained on disk.")
        try library.write([])
        let empty = try LayoutLibrary(url: url)
        try require(empty.layouts.isEmpty, "A deleted layout reappeared.")
        let invalid = Data("unreadable test data".utf8)
        try invalid.write(to: url)
        do {
            _ = try LayoutLibrary(url: url)
            throw VerificationFailure(message: "A corrupt library was silently accepted.")
        } catch is DecodingError {
            let contents = try Data(contentsOf: url)
            try require(contents == invalid, "Loading a corrupt library modified it.")
        }
    }

    private static func primaryScreen() -> NSScreen? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return NSScreen.screens.first { ($0.deviceDescription[key] as? NSNumber)?.uint32Value == CGMainDisplayID() }
    }

    private static func runFixture(token: String) -> Int32 {
        let environment = ProcessInfo.processInfo.environment
        let parent = getppid()
        guard UUID(uuidString: token) != nil, environment["WINDOW_LAYOUT_TEST_TOKEN"] == token,
              environment["WINDOW_LAYOUT_TEST_PARENT"] == String(parent) else { return 2 }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        guard let area = primaryScreen()?.visibleFrame else { return 1 }
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Window Layouts verification " + token
        window.isReleasedWhenClosed = false
        let constrained = environment["WINDOW_LAYOUT_TEST_CONSTRAINED"] == "1"
        if constrained {
            window.minSize = CGSize(width: (area.width * 0.62).rounded(), height: 0)
        }
        // In the constrained case height already matches the target, so a refused
        // width change would otherwise look like a successful move to the right.
        window.setFrame(CGRect(x: area.minX + (area.width * 0.18).rounded(),
                               y: constrained ? area.minY : area.minY + (area.height * 0.21).rounded(),
                               width: (area.width * (constrained ? 0.62 : 0.38)).rounded(),
                               height: constrained ? area.height : (area.height * 0.43).rounded()), display: false)
        var windows = [window]
        if environment["WINDOW_LAYOUT_TEST_COUNT"] == "3" {
            for index in 1...2 {
                let extra = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable],
                                     backing: .buffered, defer: false)
                extra.title = window.title + " " + String(index)
                extra.setFrame(window.frame.offsetBy(dx: CGFloat(index * 30), dy: CGFloat(index * 20)), display: false)
                extra.isReleasedWhenClosed = false
                windows.append(extra)
            }
        }
        // Keep the disposable windows visible while the desktop switches to the fixture app.
        for fixtureWindow in windows {
            fixtureWindow.tabbingMode = .disallowed
            fixtureWindow.animationBehavior = .none
            fixtureWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 60
        let watchdog = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            if getppid() != parent || ProcessInfo.processInfo.systemUptime > deadline { app.terminate(nil) }
        }
        defer { watchdog.invalidate() }
        DispatchQueue.main.async {
            windows.dropFirst().forEach { $0.orderFront(nil) }
            window.makeKeyAndOrderFront(nil)
            app.activate(ignoringOtherApps: true)
        }
        withExtendedLifetime(windows) { app.run() }
        return 0
    }

    private static func verifyLivePlacement(windowCount: Int, constrained: Bool = false) throws {
        guard let executable = Bundle.main.executableURL, let bundleID = Bundle.main.bundleIdentifier else {
            throw VerificationFailure(message: "Run --live-test using the executable inside the built app bundle.")
        }
        let token = UUID().uuidString, expectedTitle = "Window Layouts verification " + token
        let fixture = Process()
        fixture.executableURL = executable
        fixture.arguments = ["--fixture-window", token]
        var environment = ProcessInfo.processInfo.environment
        environment["WINDOW_LAYOUT_TEST_TOKEN"] = token
        environment["WINDOW_LAYOUT_TEST_PARENT"] = String(getpid())
        environment["WINDOW_LAYOUT_TEST_COUNT"] = String(windowCount)
        environment["WINDOW_LAYOUT_TEST_CONSTRAINED"] = constrained ? "1" : "0"
        fixture.environment = environment
        try fixture.run()
        defer {
            if fixture.isRunning { fixture.terminate() }
            fixture.waitUntilExit()
        }
        let pid = fixture.processIdentifier, engine = WindowEngine(onlyPID: pid)
        func waitFor(_ description: String, seconds: TimeInterval = 4, until: () -> Bool) throws {
            let deadline = ProcessInfo.processInfo.systemUptime + seconds
            repeat {
                try require(fixture.isRunning, "The disposable test window closed during \(description).")
                if until() { return }
                _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
            } while ProcessInfo.processInfo.systemUptime < deadline
            throw VerificationFailure(message: "Timed out waiting for \(description).")
        }
        // Query Quartz independently of the engine's AX reads, and accept only the
        // layer-zero windows of the process this invocation just launched.
        func observedFrames() -> [CGRect] {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] ?? []
            let owned = list.filter {
                ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid &&
                ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0
            }
            return owned.compactMap {
                guard let bounds = $0[kCGWindowBounds as String] as? NSDictionary else { return nil }
                return CGRect(dictionaryRepresentation: bounds)
            }
        }
        func verifyFrame(_ expected: CGRect, _ action: String) throws {
            var actual: CGRect?
            do {
                try waitFor(action) {
                    actual = observedFrames().first
                    guard let actual else { return false }
                    return abs(actual.minX - expected.minX) <= 1 && abs(actual.minY - expected.minY) <= 1 &&
                        abs(actual.width - expected.width) <= 1 && abs(actual.height - expected.height) <= 1
                }
            } catch {
                throw VerificationFailure(message: "\(action) expected \(expected), observed \(String(describing: actual)). \(error.localizedDescription)")
            }
        }
        var original = [SavedWindow]()
        try waitFor("the disposable window to become accessible", seconds: 10) {
            original = engine.capture()
            return original.count == windowCount && original.allSatisfy {
                $0.bundleID == bundleID && $0.title.hasPrefix(expectedTitle)
            } && observedFrames().count == windowCount
        }
        guard let before = observedFrames().first, let screen = primaryScreen() else {
            throw VerificationFailure(message: "The disposable window or its display became unavailable.")
        }
        let visible = screen.visibleFrame
        let area = CGRect(x: visible.minX, y: CGDisplayBounds(CGMainDisplayID()).height - visible.maxY,
                          width: visible.width, height: visible.height)
        if windowCount > 1 {
            let result = try engine.arrangeEvenly()
            try require(result.placed == windowCount && result.skipped == 0 && result.limited == 0,
                        "Even tiling reported \(result.placed) placed, \(result.skipped) skipped and \(result.limited) constrained.")
            let expected = WindowGeometry.evenTiles(count: windowCount, in: area)
            try waitFor("even tiling") {
                let frames = observedFrames()
                return frames.count == expected.count && expected.allSatisfy(frames.contains)
            }
            return
        }
        func expectedFrame(_ position: SnapPosition) throws -> CGRect {
            guard let expected = WindowGeometry.frame(for: position, in: area, current: before) else {
                throw VerificationFailure(message: "Missing frame for \(position.title).")
            }
            return expected
        }
        if constrained {
            try engine.snap(.leftTwoThirds)
            try verifyFrame(try expectedFrame(.leftTwoThirds), "A snap larger than the minimum size")
            try engine.snap(.restore)
            try verifyFrame(before, "Restore before testing a refused resize")
            let outcome = Result { try engine.snap(.right, directional: true) }
            if case .success = outcome {
                throw VerificationFailure(message: "Right snap reported success on a window too wide to fit.")
            }
            try verifyFrame(before, "Refused right snap preserved the original size and position")
            return
        }
        let rightHalf = try expectedFrame(.right)
        try require(abs(before.width - rightHalf.width) > 1 && abs(before.height - rightHalf.height) > 1 &&
                    abs(before.minX - rightHalf.minX) > 1, "Right snap fixture needs to change both size and position.")
        try engine.snap(.right, directional: true)
        try verifyFrame(rightHalf, "Right arrow resized and moved the floating window")
        try engine.snap(.restore)
        try verifyFrame(before, "Restore after right snap")

        let directPositions = arrowCases.map(\.start) + [
            .leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds
        ]
        for position in directPositions {
            try engine.snap(position)
            try verifyFrame(try expectedFrame(position), "Direct \(position.title)")
        }
        for (start, expected) in arrowCases {
            for (arrow, destination) in zip(arrows, expected) {
                try engine.snap(start)
                try verifyFrame(try expectedFrame(start), "Start at \(start.title)")
                try engine.snap(arrow, directional: true)
                try verifyFrame(try expectedFrame(destination),
                                "\(start.title) plus \(arrow.title) arrow to \(destination.title)")
            }
        }
        let secondRestore = engine.apply(original)
        try require(secondRestore.applied == 1 && secondRestore.skipped == 0, "The fixture failed to return to its floating frame.")
        try verifyFrame(before, "Reset the fixture to its floating frame")
        try engine.snap(.center)
        try verifyFrame(try expectedFrame(.center), "Center preserved the fixture size")
        try engine.snap(.maximize)
        try verifyFrame(area, "Maximize before the grid test")

        let region = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        try engine.snapRegion(region)
        guard let expectedRegion = WindowGeometry.project(region, into: area) else {
            throw VerificationFailure(message: "The test grid region was invalid.")
        }
        try verifyFrame(expectedRegion, "the selected grid region")
        try engine.snap(.restore)
        try verifyFrame(area, "Restore")
        let result = engine.apply(original)
        try require(result.applied == 1 && result.skipped == 0, "The test layout did not match exactly one window.")
        try verifyFrame(before, "layout application")
    }
}
