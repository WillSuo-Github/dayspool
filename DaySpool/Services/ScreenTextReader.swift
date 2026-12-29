import CoreGraphics
import ScreenCaptureKit
import Vision

enum ScreenTextReader {
    struct Observation: Equatable, Sendable {
        let text: String
        /// Normalized Vision coordinates (origin at bottom-left, x/y in 0...1).
        let boundingBox: CGRect
        let confidence: Float
    }

    struct Snapshot {
        let fingerprint: Data?
        let structured: StructuredOCR
        var text: String { structured.searchableBody }
    }

    static func read(pid: pid_t, target: FocusedWindow, previous: Data?) async throws -> Snapshot? {
        try Task.checkCancellation()
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        // Filter to standard layer-0 windows of the focused process matching the focused window frame.
        // Note: Chrome/Electron/WeChat often format SCWindow.title slightly differently from AXTitle
        // (e.g. Chrome appends " - Google Chrome - Profile" in AXTitle but omits it in SCWindow.title).
        let sameFrameWindows = content.windows.filter { window in
            window.owningApplication?.processID == pid &&
                window.isOnScreen &&
                window.windowLayer == 0 &&
                sameFrame(window.frame, target.frame)
        }
        let window: SCWindow? = {
            if let exact = sameFrameWindows.first(where: { $0.title == target.title }) {
                return exact
            }
            if !target.title.isEmpty,
               let fuzzy = sameFrameWindows.first(where: { win in
                   guard let t = win.title, !t.isEmpty else { return false }
                   return target.title.hasPrefix(t) || t.hasPrefix(target.title) ||
                       target.title.contains(t) || t.contains(target.title)
               }) {
                return fuzzy
            }
            if sameFrameWindows.count == 1 {
                return sameFrameWindows.first
            }
            return nil
        }()
        guard let window else { return nil }
        try Task.checkCancellation()
        let config = SCStreamConfiguration()
        let scale = min(2, 1800 / max(window.frame.width, window.frame.height))
        config.width = max(1, Int(window.frame.width * scale))
        config.height = max(1, Int(window.frame.height * scale))
        config.showsCursor = false
        config.capturesAudio = false
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window),
            configuration: config
        )
        try Task.checkCancellation()
        let worker = Task.detached(priority: .utility) { () throws -> Snapshot? in
            try Task.checkCancellation()
            let fingerprint = Self.fingerprint(image)
            if let fingerprint, let previous, Self.fingerprintsAreSimilar(fingerprint, previous) { return nil }
            return Snapshot(fingerprint: fingerprint, structured: try recognize(in: image))
        }
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }

    static func recognizeText(in image: CGImage) throws -> String {
        try recognize(in: image).searchableBody
    }

    static func recognize(in image: CGImage) throws -> StructuredOCR {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let desired = ["zh-Hans", "zh-Hant", "en-US"].filter(supported.contains)
        if !desired.isEmpty { request.recognitionLanguages = desired }
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        let observations: [Observation] = (request.results ?? []).compactMap { item in
            guard let candidate = item.topCandidates(1).first else { return nil }
            return Observation(text: candidate.string, boundingBox: item.boundingBox, confidence: candidate.confidence)
        }
        return structure(observations)
    }

    /// Reconstructs clean semantic regions (`header`, `sidebar`, `main`, `secondary`) from Vision boxes.
    static func structure(_ observations: [Observation]) -> StructuredOCR {
        let clean = observations.compactMap { item -> Observation? in
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !isLikelyNoise(trimmed, box: item.boundingBox, confidence: item.confidence) else {
                return nil
            }
            return Observation(text: trimmed, boundingBox: item.boundingBox, confidence: item.confidence)
        }
        guard !clean.isEmpty else { return StructuredOCR() }

        // Separate compact top window bar / tab strip when body content exists below it.
        let hasBodyBelowHeader = clean.contains { $0.boundingBox.midY < 0.91 }
        var headerObs: [Observation] = []
        var bodyObs: [Observation] = []
        for obs in clean {
            if hasBodyBelowHeader && obs.boundingBox.midY >= 0.915 && obs.boundingBox.height <= 0.055 {
                headerObs.append(obs)
            } else {
                bodyObs.append(obs)
            }
        }

        // Detect a true vertical gutter separating a left sidebar from main content.
        var sidebarObs: [Observation] = []
        var remainingObs = bodyObs
        if let splitX = findColumnGutter(in: bodyObs, range: 0.14...0.34, minLeftCount: 3, minRightCount: 2, leftMustBeNarrower: true) {
            sidebarObs = bodyObs.filter { $0.boundingBox.midX < splitX }
            remainingObs = bodyObs.filter { $0.boundingBox.midX >= splitX }
        }

        // Optionally detect a right inspector/secondary pane when a clear vertical gutter exists.
        var mainObs = remainingObs
        var secondaryObs: [Observation] = []
        if let rightSplitX = findColumnGutter(in: remainingObs, range: 0.66...0.86, minLeftCount: 3, minRightCount: 3, leftMustBeNarrower: false) {
            let leftCandidate = remainingObs.filter { $0.boundingBox.midX < rightSplitX }
            let rightCandidate = remainingObs.filter { $0.boundingBox.midX >= rightSplitX }
            let leftChars = leftCandidate.reduce(0) { $0 + $1.text.count }
            let rightChars = rightCandidate.reduce(0) { $0 + $1.text.count }
            if leftChars >= rightChars {
                mainObs = leftCandidate
                secondaryObs = rightCandidate
            }
        }

        return StructuredOCR(
            header: capLines(mergeLines(headerObs), maxChars: 500),
            sidebar: capLines(mergeLines(sidebarObs), maxChars: 1_200),
            main: capLines(mergeLines(mainObs), maxChars: 5_000),
            secondary: capLines(mergeLines(secondaryObs), maxChars: 1_500)
        )
    }

    private static func isLikelyNoise(_ text: String, box: CGRect, confidence: Float) -> Bool {
        if confidence < 0.30 { return true }
        let scalars = text.unicodeScalars
        let hasAlphaNum = scalars.contains { CharacterSet.alphanumerics.contains($0) }
        // Drop lone decorative symbols/arrows/pipes (e.g. "←", "〔", "•", "|").
        if !hasAlphaNum && text.count <= 2 { return true }
        // Drop tiny low-confidence icon hallucinations (e.g. sidebar icons misread as "孕", "品", "oL").
        if text.count <= 2 && confidence < 0.65 && box.width < 0.03 && box.height < 0.035 {
            return true
        }
        return false
    }

    private static func findColumnGutter(
        in observations: [Observation],
        range: ClosedRange<CGFloat>,
        minLeftCount: Int,
        minRightCount: Int,
        leftMustBeNarrower: Bool
    ) -> CGFloat? {
        guard observations.count >= minLeftCount + minRightCount else { return nil }
        let tolerance: CGFloat = 0.012
        var bestX: CGFloat?
        var bestScore: CGFloat = -1

        var candidate = range.lowerBound
        while candidate <= range.upperBound + 0.0001 {
            var leftCount = 0
            var rightCount = 0
            var crossing = 0
            var leftMinY: CGFloat = 1, leftMaxY: CGFloat = 0
            var rightSpan: CGFloat = 0
            var leftSpan: CGFloat = 0

            for obs in observations {
                let box = obs.boundingBox
                if box.maxX <= candidate + tolerance {
                    leftCount += 1
                    leftMinY = min(leftMinY, box.minY)
                    leftMaxY = max(leftMaxY, box.maxY)
                    leftSpan = max(leftSpan, box.maxX)
                } else if box.minX >= candidate - tolerance {
                    rightCount += 1
                    rightSpan = max(rightSpan, box.maxX - candidate)
                } else {
                    crossing += 1
                }
            }

            let maxAllowedCross = max(1, observations.count / 12)
            let verticalStack = leftMaxY - leftMinY
            let widthOK = !leftMustBeNarrower || (rightSpan > leftSpan * 0.9)

            if leftCount >= minLeftCount &&
                rightCount >= minRightCount &&
                crossing <= maxAllowedCross &&
                verticalStack >= 0.14 &&
                widthOK {
                // Prefer cleaner gutters (fewer crossings) with balanced vertical coverage.
                let score = CGFloat(leftCount + rightCount) - CGFloat(crossing * 12) + verticalStack * 10
                if score > bestScore {
                    bestScore = score
                    bestX = candidate
                }
            }
            candidate += 0.01
        }
        return bestX
    }

    private static func mergeLines(_ observations: [Observation]) -> [String] {
        guard !observations.isEmpty else { return [] }
        // Sort top-to-bottom (higher midY first), then left-to-right.
        let sorted = observations.sorted { lhs, rhs in
            let yDiff = abs(lhs.boundingBox.midY - rhs.boundingBox.midY)
            let threshold = max(lhs.boundingBox.height, rhs.boundingBox.height) * 0.5
            if yDiff <= threshold {
                return lhs.boundingBox.minX < rhs.boundingBox.minX
            }
            return lhs.boundingBox.midY > rhs.boundingBox.midY
        }

        var rows: [[Observation]] = []
        for obs in sorted {
            if let lastRow = rows.last, let anchor = lastRow.first {
                let avgMidY = lastRow.reduce(CGFloat(0)) { $0 + $1.boundingBox.midY } / CGFloat(lastRow.count)
                let rowHeight = max(anchor.boundingBox.height, obs.boundingBox.height)
                if abs(obs.boundingBox.midY - avgMidY) <= max(0.012, rowHeight * 0.55) {
                    rows[rows.count - 1].append(obs)
                    continue
                }
            }
            rows.append([obs])
        }

        var lines: [String] = []
        var previous = ""
        for row in rows {
            let ordered = row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
            let joined = ordered.map(\.text).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joined.isEmpty, joined != previous else { continue }
            lines.append(joined)
            previous = joined
        }
        return lines
    }

    private static func capLines(_ lines: [String], maxChars: Int) -> [String] {
        var result: [String] = []
        var total = 0
        for line in lines {
            let cost = line.count + (result.isEmpty ? 0 : 1)
            if total + cost > maxChars {
                let remaining = maxChars - total - (result.isEmpty ? 0 : 1)
                if remaining > 24 {
                    result.append(String(line.prefix(remaining)))
                }
                break
            }
            result.append(line)
            total += cost
        }
        return result
    }

    private static func fingerprint(_ image: CGImage) -> Data? {
        let side = 32
        var pixels = Data(count: side * side)
        let succeeded = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return succeeded ? pixels : nil
    }

    /// Treats tiny single-pixel perturbations (cursor blink, status-bar clock tick, subtle hover)
    /// as visually unchanged so Vision OCR doesn't re-run every 15s on static windows, while
    /// genuine text edits, scrolling, or new messages still trigger recognition immediately.
    static func fingerprintsAreSimilar(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return false }
        if lhs == rhs { return true }
        var changedPixels = 0
        var totalDiff = 0
        lhs.withUnsafeBytes { aBuf in
            rhs.withUnsafeBytes { bBuf in
                let a = aBuf.bindMemory(to: UInt8.self)
                let b = bBuf.bindMemory(to: UInt8.self)
                for i in 0..<a.count {
                    let diff = abs(Int(a[i]) - Int(b[i]))
                    totalDiff += diff
                    if diff >= 6 {
                        changedPixels += 1
                    }
                }
            }
        }
        return changedPixels <= 4 && totalDiff < lhs.count
    }

    private static func sameFrame(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 6 && abs(lhs.minY - rhs.minY) <= 6 &&
            abs(lhs.width - rhs.width) <= 6 && abs(lhs.height - rhs.height) <= 6
    }

    /// Extracts a concise, meaningful window/conversation title from structured OCR when an app
    /// (e.g. T3 Code New Thread/Automations, ChatGPT, WeChat) only exposed a bare app-name title.
    static func extractTitleHint(from structured: StructuredOCR, appName: String) -> String? {
        let noiseTokens: Set<String> = [
            "t3 code", "nightly", "beta", "search", "working", "pinned", "threads",
            "new thread", "new chat", "chats", "weixin", "wechat", "chatgpt", "dot",
            "no project", "done", "today", "yesterday", "messages", "contacts", "settings"
        ]

        // 1. Prefer structured top header lines (e.g. "Bittorrent-macOS / New thread", chat contact name)
        for line in structured.header {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 3 && trimmed.count <= 90 else { continue }
            if AccessibilityReader.isBareTitle(trimmed, appName: appName) { continue }
            if noiseTokens.contains(trimmed.lowercased()) { continue }
            return trimmed
        }

        // 2. Check top main-pane lines for clear project/page headers (e.g. "What should we build in Bittorrent-macos?")
        for line in structured.main.prefix(5) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 4 && trimmed.count <= 90 else { continue }
            let lower = trimmed.lowercased()
            if lower.hasPrefix("what should we build in ") {
                let project = String(trimmed.dropFirst("what should we build in ".count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "?？ "))
                if !project.isEmpty {
                    return "\(project) / New thread"
                }
            }
            if trimmed.contains(" / "), !AccessibilityReader.isBareTitle(trimmed, appName: appName) {
                return trimmed
            }
        }
        return nil
    }
}
