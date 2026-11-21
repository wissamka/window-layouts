import AppKit
import Carbon

final class WindowHotkeys {
    private enum Action {
        case snap(SnapPosition)
        case grid
        case menu
    }

    private struct Binding {
        let key: Int
        let legend: String
        let action: Action
    }

    private static let signature: OSType = 0x574C4159 // WLAY
    private static let bindings: [Binding] = [
        Binding(key: kVK_LeftArrow, legend: "←", action: .snap(.left)),
        Binding(key: kVK_RightArrow, legend: "→", action: .snap(.right)),
        Binding(key: kVK_UpArrow, legend: "↑", action: .snap(.maximize)),
        Binding(key: kVK_DownArrow, legend: "↓", action: .snap(.restore)),
        Binding(key: kVK_ANSI_G, legend: "G", action: .grid),
        Binding(key: kVK_Space, legend: "Space", action: .menu)
    ]
    var onGrid: (() -> Void)?
    var onMenu: (() -> Void)?
    private var onSnap: ((SnapPosition) -> Void)?
    private var eventHandler: EventHandlerRef?
    private var registrations: [EventHotKeyRef] = []

    static func label(for position: SnapPosition) -> String? {
        for binding in bindings {
            if case let .snap(snap) = binding.action, snap == position {
                return "⌃⌥⌘" + binding.legend
            }
        }
        return nil
    }

    func register(handler: @escaping (SnapPosition) -> Void) -> [String] {
        unregister()
        onSnap = handler
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == WindowHotkeys.signature,
                  WindowHotkeys.bindings.indices.contains(Int(key.id)) else {
                return OSStatus(eventNotHandledErr)
            }
            let manager = Unmanaged<WindowHotkeys>.fromOpaque(context).takeUnretainedValue()
            switch WindowHotkeys.bindings[Int(key.id)].action {
            case .snap(let position): manager.onSnap?(position)
            case .grid: manager.onGrid?()
            case .menu: manager.onMenu?()
            }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        guard result == noErr else { return Self.bindings.map { "⌃⌥⌘" + $0.legend } }
        var unavailable = [String]()
        for (index, binding) in Self.bindings.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index))
            let status = RegisterEventHotKey(UInt32(binding.key), UInt32(controlKey | optionKey | cmdKey),
                                             id, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { registrations.append(ref) }
            else { unavailable.append("⌃⌥⌘" + binding.legend) }
        }
        return unavailable
    }

    private func unregister() {
        registrations.forEach { UnregisterEventHotKey($0) }
        registrations.removeAll()
        if let eventHandler { RemoveEventHandler(eventHandler) }
        eventHandler = nil
    }

    deinit { unregister() }
}
