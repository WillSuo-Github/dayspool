import AppKit
import ApplicationServices

struct FocusedWindow: Equatable {
    let title: String
    let frame: CGRect
}

struct FocusSnapshot {
    let window: FocusedWindow?
    let element: AXUIElement?
    let role: String?
    let subrole: String?
    var fieldHint: String? = nil

    var canReadText: Bool {
        guard window != nil, !isProtected, let role else { return false }
        return role == (kAXTextAreaRole as String) || role == (kAXTextFieldRole as String)
    }

    var canCaptureWindow: Bool {
        window != nil && !isProtected
    }

    var isProtected: Bool {
        if let window, ContentPolicy.isPrivateTitle(window.title) { return true }
        if subrole == (kAXSecureTextFieldSubrole as String) ||
            role?.localizedCaseInsensitiveContains("secure") == true ||
            subrole?.localizedCaseInsensitiveContains("secure") == true {
            return true
        }
        if let fieldHint, !fieldHint.isEmpty, Self.isSensitiveHint(fieldHint) {
            return true
        }
        return false
    }

    static func isSensitiveHint(_ hint: String) -> Bool {
        let markers = [
            "password", "passcode", "passwd", "one-time", "otp", "2fa", "mfa",
            "cvv", "cvc", "security code", "pin code", "secret key", "api key",
            "密码", "口令", "验证码", "安全码"
        ]
        return markers.contains { hint.localizedCaseInsensitiveContains($0) }
    }
}

enum AccessibilityReader {
    static var permissionName: String {
        if #available(macOS 27.0, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }

    static func requestPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func focus(pid: pid_t) -> FocusSnapshot? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let window = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute) else {
            return nil
        }
        let title = value(window, kAXTitleAttribute) as? String ?? ""
        let position = value(window, kAXPositionAttribute)
        let size = value(window, kAXSizeAttribute)
        var origin = CGPoint.zero, bounds = CGSize.zero
        let frame: FocusedWindow?
        if let position, let size, CFGetTypeID(position) == AXValueGetTypeID(),
           CFGetTypeID(size) == AXValueGetTypeID(),
           AXValueGetValue(position as! AXValue, .cgPoint, &origin),
           AXValueGetValue(size as! AXValue, .cgSize, &bounds), bounds.width > 0, bounds.height > 0 {
            frame = FocusedWindow(title: title, frame: CGRect(origin: origin, size: bounds))
        } else {
            frame = nil
        }
        let field = element(app, kAXFocusedUIElementAttribute)
        let role = field.flatMap { value($0, kAXRoleAttribute) as? String }
        let subrole = field.flatMap { value($0, kAXSubroleAttribute) as? String }
        var fieldHint: String? = nil
        if let field, role == (kAXTextFieldRole as String) || role == (kAXTextAreaRole as String) {
            let parts = [
                value(field, kAXTitleAttribute) as? String,
                value(field, kAXDescriptionAttribute) as? String,
                value(field, kAXPlaceholderValueAttribute) as? String,
                value(field, kAXIdentifierAttribute) as? String
            ].compactMap { $0 }.filter { !$0.isEmpty }
            if !parts.isEmpty { fieldHint = parts.joined(separator: " ") }
        }
        return FocusSnapshot(window: frame, element: field, role: role, subrole: subrole, fieldHint: fieldHint)
    }

    static func markedTextRange(_ element: AXUIElement) -> CFRange? {
        guard let raw = value(element, "AXMarkedTextRange"),
              CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(raw as! AXValue, .cfRange, &range), range.length > 0 else { return nil }
        return range
    }

    static func hasMarkedText(_ element: AXUIElement) -> Bool {
        markedTextRange(element) != nil
    }

    /// Removes uncommitted IME marked/preedit text (e.g. inline Chinese Pinyin candidate previews)
    /// using UTF-16 offsets from AXMarkedTextRange.
    static func stripMarkedRange(from text: String, location: Int, length: Int) -> String {
        guard location >= 0, length > 0 else { return text }
        let ns = text as NSString
        guard location <= ns.length, location + length <= ns.length else { return text }
        let before = ns.substring(to: location)
        let after = ns.substring(from: location + length)
        return before + after
    }

    static func readTextState(_ focus: FocusSnapshot) -> (committed: String, raw: String, isComposing: Bool)? {
        guard let raw = readText(focus), let element = focus.element else { return nil }
        if let marked = markedTextRange(element) {
            let committed = stripMarkedRange(from: raw, location: marked.location, length: marked.length)
            return (committed, raw, true)
        }
        return (raw, raw, false)
    }

    static func readText(_ focus: FocusSnapshot) -> String? {
        guard focus.canReadText, let element = focus.element else { return nil }
        let maxChars = 65_536
        let length = value(element, kAXNumberOfCharactersAttribute) as? Int
        if let length, !(0...maxChars).contains(length) { return nil }
        if let raw = value(element, kAXValueAttribute),
           let text = (raw as? String) ?? (raw as? NSAttributedString)?.string {
            return text.utf16.count <= maxChars ? text : nil
        }
        // A valid text area may expose its contents only through a range query.
        guard let length else { return nil }
        if length == 0 { return "" }
        var range = CFRange(location: 0, length: length)
        guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &result
        ) == .success, let text = result as? String, text.utf16.count <= maxChars else { return nil }
        return text
    }

    private static func element(_ element: AXUIElement, _ key: String) -> AXUIElement? {
        guard let item = value(element, key), CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
        return (item as! AXUIElement)
    }

    private static func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }
}

/// Event-driven Accessibility observer for `kAXValueChangedNotification` so rapid
/// IME commits followed immediately by Enter/Send are captured within milliseconds
/// instead of being missed between polling ticks.
@MainActor
final class AXValueObserver {
    private var observer: AXObserver?
    private var observedPID: pid_t?
    private var observedElement: AXUIElement?
    private let onValueChanged: () -> Void
    private let onFocusChanged: () -> Void

    init(onValueChanged: @escaping () -> Void, onFocusChanged: @escaping () -> Void = {}) {
        self.onValueChanged = onValueChanged
        self.onFocusChanged = onFocusChanged
    }

    func observe(pid: pid_t, element: AXUIElement?) {
        let samePID = observedPID == pid
        let sameElement: Bool = {
            switch (observedElement, element) {
            case (nil, nil): true
            case let (a?, b?): CFEqual(a, b)
            default: false
            }
        }()
        if samePID && sameElement { return }
        stop()
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon else { return }
            let box = Unmanaged<AXValueObserver>.fromOpaque(refcon).takeUnretainedValue()
            let notifName = notification as String
            MainActor.assumeIsolated {
                if notifName == (kAXFocusedUIElementChangedNotification as String) {
                    box.onFocusChanged()
                } else {
                    box.onValueChanged()
                }
            }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let observer = created else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let appElement = AXUIElementCreateApplication(pid)
        _ = AXObserverAddNotification(observer, appElement, kAXFocusedUIElementChangedNotification as CFString, refcon)
        let notifications = [kAXValueChangedNotification, kAXSelectedTextChangedNotification]
        for name in notifications {
            if let element {
                _ = AXObserverAddNotification(observer, element, name as CFString, refcon)
            }
            _ = AXObserverAddNotification(observer, appElement, name as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        self.observer = observer
        self.observedPID = pid
        self.observedElement = element
    }

    func stop() {
        if let observer {
            let notifications = [kAXValueChangedNotification, kAXSelectedTextChangedNotification]
            if let element = observedElement {
                for name in notifications {
                    AXObserverRemoveNotification(observer, element, name as CFString)
                }
            }
            if let pid = observedPID {
                let appElement = AXUIElementCreateApplication(pid)
                AXObserverRemoveNotification(observer, appElement, kAXFocusedUIElementChangedNotification as CFString)
                for name in notifications {
                    AXObserverRemoveNotification(observer, appElement, name as CFString)
                }
            }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        observedPID = nil
        observedElement = nil
    }

    deinit {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }
}
