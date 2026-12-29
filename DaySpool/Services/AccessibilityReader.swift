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
    let fieldHint: String?
    let browserURL: String?
    let isProtected: Bool
    let isAddressBar: Bool

    private static let addressBarNeedles: [[UInt8]] = [
        "address and search", "web_browser_address", "smart search field",
        "omnibox", "location", "地址和搜索", "地址栏"
    ].map { Array($0.utf8) }

    private static let sensitiveHintNeedles: [[UInt8]] = [
        "password", "passcode", "passwd", "one-time", "otp", "2fa", "mfa",
        "cvv", "cvc", "security code", "pin code", "secret key", "api key",
        "密码", "口令", "验证码", "安全码"
    ].map { Array($0.utf8) }

    private static let secureNeedle: [UInt8] = Array("secure".utf8)

    init(
        window: FocusedWindow?,
        element: AXUIElement?,
        role: String?,
        subrole: String?,
        fieldHint: String? = nil,
        browserURL: String? = nil
    ) {
        self.window = window
        self.element = element
        self.role = role
        self.subrole = subrole
        self.fieldHint = fieldHint
        self.browserURL = browserURL

        var protected = false
        if let window, ContentPolicy.isPrivateTitle(window.title) {
            protected = true
        } else if subrole == (kAXSecureTextFieldSubrole as String)
            || (role.map { FastStringMatch.utf8Contains(lowercasedHaystack: $0.lowercased(), lowercasedNeedleUTF8: Self.secureNeedle) } ?? false)
            || (subrole.map { FastStringMatch.utf8Contains(lowercasedHaystack: $0.lowercased(), lowercasedNeedleUTF8: Self.secureNeedle) } ?? false) {
            protected = true
        } else if let fieldHint, !fieldHint.isEmpty, Self.isSensitiveHint(fieldHint) {
            protected = true
        }
        self.isProtected = protected

        if role == (kAXTextFieldRole as String), let fieldHint, !fieldHint.isEmpty {
            self.isAddressBar = FastStringMatch.containsAnyCaseInsensitive(fieldHint, lowercasedNeedlesUTF8: Self.addressBarNeedles)
        } else {
            self.isAddressBar = false
        }
    }

    var canReadText: Bool {
        guard window != nil, !isProtected, let role else { return false }
        return role == (kAXTextAreaRole as String) || role == (kAXTextFieldRole as String)
    }

    var canCaptureWindow: Bool {
        window != nil && !isProtected
    }

    static func isSensitiveHint(_ hint: String) -> Bool {
        FastStringMatch.containsAnyCaseInsensitive(hint, lowercasedNeedlesUTF8: sensitiveHintNeedles)
    }

    /// Filters out browser-internal or auto-populated URL strings in address bars (e.g. tab switch to
    /// `chrome://whats-new/?auto=true` or `https://...`) while keeping real user search queries.
    static func looksLikeAutoFilledAddress(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let lower = trimmed.lowercased()
        let schemes = ["http://", "https://", "chrome://", "about:", "edge://", "brave://", "arc://", "safari-", "file://", "data:"]
        if schemes.contains(where: { lower.hasPrefix($0) }) { return true }
        if lower.contains("://") || lower.contains("usp=chrome_ntp") { return true }
        // Bare domain/path with no spaces (e.g. "drive.google.com/open?id=...") auto-filled on tab switch.
        if !lower.contains(" "), lower.contains("/"), lower.contains(".") {
            return true
        }
        return false
    }
}

enum AccessibilityReader {
    private struct RichTitleCacheKey: Hashable {
        let pid: pid_t
        let axTitle: String
        let x: Int
        let y: Int
        let w: Int
        let h: Int

        init(pid: pid_t, axTitle: String, frame: CGRect) {
            self.pid = pid
            self.axTitle = axTitle
            self.x = Int((frame.origin.x / 4).rounded())
            self.y = Int((frame.origin.y / 4).rounded())
            self.w = Int((frame.size.width / 4).rounded())
            self.h = Int((frame.size.height / 4).rounded())
        }
    }

    private static let lock = NSLock()
    private static var lastAXEnableAttempt: [pid_t: Date] = [:]
    private static var richTitleCache: [RichTitleCacheKey: (title: String?, checkedAt: Date)] = [:]

    private static let chromiumBrowserBundles: Set<String> = [
        "com.google.chrome", "com.google.chrome.canary", "org.chromium.chromium",
        "com.brave.browser", "com.microsoft.edgemac", "company.thebrowser.browser",
        "com.vivaldi.vivaldi", "com.operasoftware.opera", "company.thebrowser.dia",
        "ai.perplexity.comet"
    ]

    private static let browserBundles: Set<String> = chromiumBrowserBundles.union([
        "com.apple.safari", "com.apple.safaritechnologypreview", "org.mozilla.firefox", "app.zen-browser.zen"
    ])

    /// Terminal emulators expose their entire scrollback screen buffer as an `AXTextArea`,
    /// causing stdout/stderr scrolling to be misrecorded as user typing. Capture via OCR instead.
    private static let terminalBundles: Set<String> = [
        "com.googlecode.iterm2", "com.apple.terminal", "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty", "dev.warp.warp-stable", "org.alacritty",
        "co.zeit.hyper", "com.github.wez.wezterm"
    ]

    private static let slackUnreadRegex = try! NSRegularExpression(
        pattern: #"\s+-\s+\d+\s+new\s+items?(?=\s+-\s+Slack$)"#,
        options: [.caseInsensitive]
    )
    private static let leadingUnreadMarkerRegex = try! NSRegularExpression(
        pattern: #"^(?:[!\*•]\s+|\(\d+\+?\)\s+)"#
    )

    static var permissionName: String {
        if #available(macOS 27.0, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }

    static func requestPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func suppressesTextAreaEdits(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return terminalBundles.contains(bundleID.lowercased())
    }

    /// Strips volatile unread badges (e.g. Slack's `! `, `* `, `- 2 new items`) from chat window titles
    /// so arriving notifications don't shatter activity sessions or split active typing drafts.
    static func normalizeWindowTitle(_ raw: String, bundleID: String?) -> String {
        var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return "" }
        let bundle = bundleID?.lowercased() ?? ""
        let isChatApp = bundle == "com.tinyspeck.slackmacgap" ||
            bundle.contains("discord") ||
            bundle.contains("telegram") ||
            bundle.contains("teams") ||
            bundle.contains("lark") ||
            bundle.contains("feishu")
        if isChatApp {
            let fullRange = NSRange(title.startIndex..<title.endIndex, in: title)
            title = leadingUnreadMarkerRegex.stringByReplacingMatches(in: title, range: fullRange, withTemplate: "")
            let afterLeading = NSRange(title.startIndex..<title.endIndex, in: title)
            title = slackUnreadRegex.stringByReplacingMatches(in: title, range: afterLeading, withTemplate: "")
            title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return title
    }

    /// Activates Chromium/Electron accessibility trees so focused text fields in Electron apps
    /// (T3 Code, Slack, VS Code, Cursor, etc.) and Chrome web pages are readable.
    /// Retries (rate-limited to once every 5s) when `forceRetry` is true (e.g. `AXFocusedUIElement`
    /// is still `nil` because Electron's renderer had not mounted on the very first tick).
    @discardableResult
    static func ensureAccessibilityEnabled(app: AXUIElement, pid: pid_t, bundleID: String?, forceRetry: Bool = false) -> Bool {
        let now = Date()
        lock.lock()
        let lastAttempt = lastAXEnableAttempt[pid]
        let shouldAttempt: Bool
        if let lastAttempt {
            shouldAttempt = forceRetry && now.timeIntervalSince(lastAttempt) >= 5.0
        } else {
            shouldAttempt = true
        }
        if shouldAttempt {
            if lastAXEnableAttempt.count > 256 { lastAXEnableAttempt.removeAll() }
            lastAXEnableAttempt[pid] = now
        }
        lock.unlock()
        guard shouldAttempt else { return false }

        // Detect Electron/Chromium apps dynamically: they expose `AXManualAccessibility`.
        // Newer Electron/Chromium builds require BOTH `AXManualAccessibility` AND `AXEnhancedUserInterface`
        // before WebContents populates `kAXFocusedUIElementAttribute`.
        var probe: CFTypeRef?
        let hasManualAX = AXUIElementCopyAttributeValue(app, "AXManualAccessibility" as CFString, &probe) == .success
        let isChromiumBrowser = bundleID.map { chromiumBrowserBundles.contains($0.lowercased()) } ?? false
        if hasManualAX || isChromiumBrowser {
            _ = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            _ = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            return true
        }
        return false
    }

    static func isBrowser(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return browserBundles.contains(bundleID.lowercased())
    }

    /// Strips scheme, query params, and fragments so only safe host + path is recorded.
    /// Also accepts scheme-less host/path strings from Chrome/Safari address bars (e.g. `x.com/home`).
    static func cleanBrowserURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" "), !trimmed.contains("\n") else { return nil }
        let lower = trimmed.lowercased()
        let blockedSchemes = ["chrome://", "about:", "edge://", "brave://", "arc://", "safari-", "file://", "data:", "javascript:"]
        if blockedSchemes.contains(where: { lower.hasPrefix($0) }) { return nil }

        let candidate: String
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            candidate = trimmed
        } else if !lower.contains("://"), trimmed.contains(".") {
            candidate = "https://" + trimmed
        } else {
            return nil
        }

        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              var host = url.host?.lowercased(), !host.isEmpty,
              host.contains(".") else {
            return nil
        }
        if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
        var path = url.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        if path == "/" { path = "" }
        let combined = host + path
        return combined.count > 72 ? String(combined.prefix(72)) + "…" : combined
    }

    /// Combines a browser window title with its cleaned URL while guaranteeing the URL suffix
    /// is never truncated off when the page title is long (e.g. long X posts or YouTube titles).
    static func enrichedWindowTitle(title: String, browserURL: String?, maxLength: Int = 240) -> String {
        guard let browserURL, !browserURL.isEmpty else {
            return title.count > maxLength ? String(title.prefix(max(1, maxLength - 1))) + "…" : title
        }
        if title.isEmpty { return String(browserURL.prefix(maxLength)) }
        if FastStringMatch.containsCaseInsensitive(title, browserURL) {
            return title.count > maxLength ? String(title.prefix(max(1, maxLength - 1))) + "…" : title
        }
        if let host = browserURL.split(separator: "/").first,
           browserURL == String(host),
           FastStringMatch.containsCaseInsensitive(title, String(host)) {
            return title.count > maxLength ? String(title.prefix(max(1, maxLength - 1))) + "…" : title
        }
        let suffix = " · \(browserURL)"
        if title.count + suffix.count <= maxLength {
            return title + suffix
        }
        let availableTitleChars = maxLength - suffix.count - 1
        guard availableTitleChars >= 12 else {
            return String(browserURL.prefix(maxLength))
        }
        return String(title.prefix(availableTitleChars)).trimmingCharacters(in: .whitespacesAndNewlines) + "…" + suffix
    }

    private static let bareGenericTitles: Set<String> = [
        "weixin", "wechat", "微信", "chatgpt", "dot",
        "t3 code", "t3 code (nightly)", "t3 code (beta)",
        "safari", "chrome", "google chrome", "finder", "mail",
        "antigravity", "terminal", "iterm2", "window", "untitled"
    ]

    /// Returns true when a window title carries no project/document/conversation context
    /// (empty, identical to the app name, or a bare generic app label).
    static func isBareTitle(_ title: String, appName: String?) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let lower = trimmed.lowercased()
        if let appName, !appName.isEmpty, lower == appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            return true
        }
        return bareGenericTitles.contains(lower)
    }

    /// Fallback using CoreGraphics on-screen window metadata when AX returns no window or a bare/empty title.
    /// Scores all layer-0 windows so untitled helper bars (e.g. Chrome's 1439x89 overlay or Safari panels)
    /// never mask the real titled main window behind them.
    static func topVisibleWindow(pid: pid_t, matchingFrame: CGRect? = nil, appName: String? = nil) -> FocusedWindow? {
        guard let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        var best: (window: FocusedWindow, score: Int)?
        for (index, entry) in rawList.enumerated() {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? Int32, ownerPID == pid else { continue }
            let layer = entry[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 0 else { continue }
            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1.0
            guard alpha > 0.05 else { continue }
            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 80, bounds.height >= 60 else { continue }
            let title = (entry[kCGWindowName as String] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            var score = max(0, 40 - index)
            if !title.isEmpty {
                score += isBareTitle(title, appName: appName) ? 60 : 220
            }
            if bounds.width >= 240 && bounds.height >= 160 {
                score += 50
            }
            if let target = matchingFrame {
                let close = abs(bounds.origin.x - target.origin.x) <= 24 &&
                    abs(bounds.origin.y - target.origin.y) <= 24 &&
                    abs(bounds.width - target.width) <= 32 &&
                    abs(bounds.height - target.height) <= 32
                if close { score += 160 }
            }
            if best == nil || score > best!.score {
                best = (FocusedWindow(title: title, frame: bounds), score)
            }
        }
        return best?.window
    }

    static func focus(pid: pid_t, bundleID: String? = nil, appName: String? = nil, includeBrowserURL: Bool = false) -> FocusSnapshot? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.30)
        ensureAccessibilityEnabled(app: app, pid: pid, bundleID: bundleID)

        let axWindow = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute)
        var resolvedWindow: FocusedWindow?
        if let axWindow {
            let axTitle = (value(axWindow, kAXTitleAttribute) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let position = value(axWindow, kAXPositionAttribute)
            let size = value(axWindow, kAXSizeAttribute)
            var origin = CGPoint.zero, bounds = CGSize.zero
            if let position, let size, CFGetTypeID(position) == AXValueGetTypeID(),
               CFGetTypeID(size) == AXValueGetTypeID(),
               AXValueGetValue(position as! AXValue, .cgPoint, &origin),
               AXValueGetValue(size as! AXValue, .cgSize, &bounds), bounds.width > 0, bounds.height > 0 {
                let rect = CGRect(origin: origin, size: bounds)
                var title = axTitle
                if isBareTitle(title, appName: appName) {
                    if let better = resolveRichWindowTitle(
                        app: app, axWindow: axWindow, windowFrame: rect,
                        pid: pid, appName: appName, bundleID: bundleID
                    ) {
                        title = better
                    }
                }
                resolvedWindow = FocusedWindow(title: title, frame: rect)
            }
        }
        if resolvedWindow == nil {
            if let cg = topVisibleWindow(pid: pid, appName: appName) {
                var title = cg.title
                if isBareTitle(title, appName: appName),
                   let better = resolveRichWindowTitle(
                       app: app, axWindow: axWindow, windowFrame: cg.frame,
                       pid: pid, appName: appName, bundleID: bundleID
                   ) {
                    title = better
                }
                resolvedWindow = FocusedWindow(title: title, frame: cg.frame)
            }
        }
        guard let frame = resolvedWindow else { return nil }

        var field = element(app, kAXFocusedUIElementAttribute)
        if field == nil {
            // Electron/Chromium can drop or ignore AX activation during startup/reload; retry lazily.
            if ensureAccessibilityEnabled(app: app, pid: pid, bundleID: bundleID, forceRetry: true) {
                field = element(app, kAXFocusedUIElementAttribute)
            }
        }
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

        var browserURL: String? = nil
        if includeBrowserURL, let axWindow, isBrowser(bundleID: bundleID), !ContentPolicy.isPrivateTitle(frame.title) {
            if let raw = readBrowserURL(from: axWindow) {
                browserURL = cleanBrowserURL(raw)
            }
        }

        return FocusSnapshot(window: frame, element: field, role: role, subrole: subrole, fieldHint: fieldHint, browserURL: browserURL)
    }

    /// Lightweight browser URL query that avoids re-fetching window geometry, focused element,
    /// and rich title heuristics when a browser tab title changes mid-interval.
    static func browserURL(pid: pid_t, bundleID: String?, windowTitle: String) -> String? {
        guard isBrowser(bundleID: bundleID), !ContentPolicy.isPrivateTitle(windowTitle) else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let axWindow = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute),
              let raw = readBrowserURL(from: axWindow) else { return nil }
        return cleanBrowserURL(raw)
    }

    /// Resolves a meaningful window title when `kAXTitleAttribute` is empty or just the bare app name.
    /// Rate-limited per `(pid, axTitle, windowFrame)` for 3s so bare-title apps (WeChat, ChatGPT, etc.)
    /// do not trigger `CGWindowListCopyWindowInfo` and 90-node AX tree walks every 0.5s tick.
    private static func resolveRichWindowTitle(
        app: AXUIElement,
        axWindow: AXUIElement?,
        windowFrame: CGRect,
        pid: pid_t,
        appName: String?,
        bundleID: String?
    ) -> String? {
        let rawAXTitle = axWindow.flatMap { value($0, kAXTitleAttribute) as? String } ?? ""
        let cacheKey = RichTitleCacheKey(pid: pid, axTitle: rawAXTitle, frame: windowFrame)
        let now = Date()
        lock.lock()
        if let cached = richTitleCache[cacheKey], now.timeIntervalSince(cached.checkedAt) < 3.0 {
            lock.unlock()
            return cached.title
        }
        lock.unlock()

        let resolved: String? = {
            if let axWindow, let docLabel = readDocumentLabel(from: axWindow), !isBareTitle(docLabel, appName: appName) {
                return docLabel
            }
            if let cg = topVisibleWindow(pid: pid, matchingFrame: windowFrame, appName: appName),
               !isBareTitle(cg.title, appName: appName) {
                return cg.title
            }
            if let axWindows = value(app, kAXWindowsAttribute) as? [AXUIElement] {
                for candidate in axWindows.prefix(8) {
                    let t = (value(candidate, kAXTitleAttribute) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !isBareTitle(t, appName: appName) {
                        let subrole = value(candidate, kAXSubroleAttribute) as? String
                        if subrole == (kAXStandardWindowSubrole as String) || subrole == nil {
                            return t
                        }
                    }
                    if let docLabel = readDocumentLabel(from: candidate), !isBareTitle(docLabel, appName: appName) {
                        return docLabel
                    }
                }
            }
            if let axWindow, !isBrowser(bundleID: bundleID) {
                var visited = 0
                if let header = walkForHeaderTitle(axWindow, windowFrame: windowFrame, appName: appName, depth: 0, visited: &visited) {
                    return header
                }
            }
            return nil
        }()

        lock.lock()
        if richTitleCache.count > 128 { richTitleCache.removeAll(keepingCapacity: true) }
        richTitleCache[cacheKey] = (resolved, now)
        lock.unlock()
        return resolved
    }

    static func readDocumentLabel(from window: AXUIElement) -> String? {
        guard let raw = value(window, kAXDocumentAttribute) as? String, !raw.isEmpty else { return nil }
        return cleanDocumentLabel(raw)
    }

    static func cleanDocumentLabel(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("file://"),
              let url = URL(string: trimmed) else { return nil }
        let path = url.path
        guard !path.isEmpty, path != "/" else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard let last = components.last, !last.isEmpty else { return nil }
        if components.count >= 2 {
            let parent = components[components.count - 2]
            if parent != "Users" && parent != NSUserName() && !parent.isEmpty {
                return "\(parent) / \(last)"
            }
        }
        return last
    }

    private static let ignoredHeaderTokens: Set<String> = [
        "search", "new chat", "chats", "new thread", "working", "pinned", "threads",
        "all inboxes", "inbox", "back", "forward", "settings", "preferences",
        "close", "minimize", "zoom", "file", "edit", "view", "window", "help",
        "nightly", "beta", "t3 code", "weixin", "wechat", "chatgpt", "dot",
        "no project", "done", "today", "yesterday", "messages", "contacts"
    ]

    private static func walkForHeaderTitle(
        _ el: AXUIElement,
        windowFrame: CGRect,
        appName: String?,
        depth: Int,
        visited: inout Int
    ) -> String? {
        guard depth <= 9, visited < 90 else { return nil }
        visited += 1
        let role = value(el, kAXRoleAttribute) as? String ?? ""

        // Electron / WebView document title often carries the live view title even when NSWindow.title is bare.
        if role == "AXWebArea" {
            let webTitle = (value(el, kAXTitleAttribute) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !webTitle.isEmpty, !isBareTitle(webTitle, appName: appName),
               !ignoredHeaderTokens.contains(webTitle.lowercased()),
               webTitle.count >= 2 {
                return String(webTitle.prefix(90))
            }
        }

        if role == "AXHeading" || role == (kAXStaticTextRole as String) {
            let rawText = (value(el, kAXTitleAttribute) as? String)
                ?? (value(el, kAXValueAttribute) as? String)
                ?? ""
            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.count >= 2 && text.count <= 90,
               !isBareTitle(text, appName: appName),
               !ignoredHeaderTokens.contains(text.lowercased()),
               !looksLikeShortTimestampOrCounter(text) {
                if role == "AXHeading" {
                    return text
                }
                // For AXStaticText, only accept elements in the top header bar (top 115pt of window).
                if let pos = value(el, kAXPositionAttribute), CFGetTypeID(pos) == AXValueGetTypeID() {
                    var pt = CGPoint.zero
                    if AXValueGetValue(pos as! AXValue, .cgPoint, &pt),
                       pt.y >= windowFrame.minY - 8 && pt.y <= windowFrame.minY + 115 {
                        return text
                    }
                }
            }
        }

        guard let children = value(el, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        for child in children.prefix(14) {
            if let hit = walkForHeaderTitle(child, windowFrame: windowFrame, appName: appName, depth: depth + 1, visited: &visited) {
                return hit
            }
        }
        return nil
    }

    private static func looksLikeShortTimestampOrCounter(_ text: String) -> Bool {
        if text.count <= 6, text.allSatisfy({ $0.isNumber || $0 == ":" || $0 == "m" || $0 == "h" || $0 == "s" || $0 == "d" || $0 == " " || $0 == "%" }) {
            return true
        }
        return false
    }

    private static func readBrowserURL(from window: AXUIElement) -> String? {
        if let doc = value(window, kAXDocumentAttribute) as? String, doc.hasPrefix("http") {
            return doc
        }
        var visited = 0
        return walkForBrowserURL(window, depth: 0, visited: &visited)
    }

    private static func walkForBrowserURL(_ el: AXUIElement, depth: Int, visited: inout Int) -> String? {
        guard depth <= 10, visited < 140 else { return nil }
        visited += 1
        let role = value(el, kAXRoleAttribute) as? String ?? ""
        if role == "AXMenuBar" || role == "AXMenu" { return nil }

        if let raw = value(el, "AXURL") {
            if let url = raw as? URL, (url.scheme == "http" || url.scheme == "https") {
                return url.absoluteString
            }
            if let str = raw as? String, str.hasPrefix("http") {
                return str
            }
        }

        // Chrome & Safari expose the active tab URL in the address bar AXTextField's AXValue.
        if role == (kAXTextFieldRole as String) {
            let hint = [
                value(el, kAXDescriptionAttribute) as? String,
                value(el, kAXTitleAttribute) as? String,
                value(el, kAXIdentifierAttribute) as? String
            ].compactMap { $0 }.joined(separator: " ").lowercased()
            let addressMarkers = ["address", "omnibox", "smart search", "web_browser_address", "location", "地址"]
            if addressMarkers.contains(where: { hint.contains($0) }),
               let val = value(el, kAXValueAttribute) as? String,
               cleanBrowserURL(val) != nil {
                return val
            }
        }

        guard let children = value(el, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        // Prioritize toolbar and web area containers before tab buttons (fetch each child's role once).
        let prioritized = children.prefix(18)
            .map { child -> (element: AXUIElement, priority: Int) in
                let r = value(child, kAXRoleAttribute) as? String ?? ""
                let p = (r == "AXToolbar" || r == "AXWebArea" || r == "AXTextField") ? 0 : (r == "AXTabGroup" ? 2 : 1)
                return (child, p)
            }
            .sorted { $0.priority < $1.priority }
        for item in prioritized {
            if let hit = walkForBrowserURL(item.element, depth: depth + 1, visited: &visited) {
                return hit
            }
        }
        return nil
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

/// Event-driven Accessibility observer for focused text inputs (`kAXValueChangedNotification` /
/// `kAXSelectedTextChangedNotification` on the focused element ONLY, never app-wide wildcards)
/// plus app-level `kAXFocusedUIElementChangedNotification`, with leading+trailing coalescing so
/// rapid UI bursts never saturate the Main Thread while first-keystroke latency stays at 0ms.
@MainActor
final class AXValueObserver {
    private var observer: AXObserver?
    private var observedPID: pid_t?
    private var observedElement: AXUIElement?
    private let onValueChanged: () -> Void
    private let onFocusChanged: () -> Void
    private var lastValueFireAt: TimeInterval = 0
    private var pendingValueWork: DispatchWorkItem?
    private var lastFocusFireAt: TimeInterval = 0
    private var pendingFocusWork: DispatchWorkItem?
    private static let valueCoalesceInterval: TimeInterval = 0.045
    private static let focusCoalesceInterval: TimeInterval = 0.040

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
                    box.dispatchCoalescedFocus()
                } else {
                    box.dispatchCoalescedValue()
                }
            }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let observer = created else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let appElement = AXUIElementCreateApplication(pid)
        _ = AXObserverAddNotification(observer, appElement, kAXFocusedUIElementChangedNotification as CFString, refcon)
        // Subscribe to value/selection notifications ONLY on the focused text input itself.
        // Registering them on `appElement` floods the main thread with unrelated scrollbar,
        // progress bar, and streaming-response DOM mutations across the entire frontmost app.
        if let element {
            _ = AXObserverAddNotification(observer, element, kAXValueChangedNotification as CFString, refcon)
            _ = AXObserverAddNotification(observer, element, kAXSelectedTextChangedNotification as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        self.observer = observer
        self.observedPID = pid
        self.observedElement = element
    }

    private func dispatchCoalescedValue() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - lastValueFireAt
        if elapsed >= Self.valueCoalesceInterval {
            pendingValueWork?.cancel()
            pendingValueWork = nil
            lastValueFireAt = now
            onValueChanged()
            return
        }
        guard pendingValueWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingValueWork = nil
            self.lastValueFireAt = ProcessInfo.processInfo.systemUptime
            self.onValueChanged()
        }
        pendingValueWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (Self.valueCoalesceInterval - elapsed), execute: work)
    }

    private func dispatchCoalescedFocus() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - lastFocusFireAt
        if elapsed >= Self.focusCoalesceInterval {
            pendingFocusWork?.cancel()
            pendingFocusWork = nil
            lastFocusFireAt = now
            onFocusChanged()
            return
        }
        guard pendingFocusWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingFocusWork = nil
            self.lastFocusFireAt = ProcessInfo.processInfo.systemUptime
            self.onFocusChanged()
        }
        pendingFocusWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (Self.focusCoalesceInterval - elapsed), execute: work)
    }

    func stop() {
        pendingValueWork?.cancel()
        pendingValueWork = nil
        pendingFocusWork?.cancel()
        pendingFocusWork = nil
        if let observer {
            if let element = observedElement {
                AXObserverRemoveNotification(observer, element, kAXValueChangedNotification as CFString)
                AXObserverRemoveNotification(observer, element, kAXSelectedTextChangedNotification as CFString)
            }
            if let pid = observedPID {
                let appElement = AXUIElementCreateApplication(pid)
                AXObserverRemoveNotification(observer, appElement, kAXFocusedUIElementChangedNotification as CFString)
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
