import Foundation

enum TimelineMode: String, CaseIterable, Identifiable {
    case story
    case raw

    var id: String { rawValue }

    var title: String {
        switch self {
        case .story: "Story"
        case .raw: "All Events"
        }
    }
}

struct WindowSegment: Identifiable, Equatable, Sendable {
    let title: String
    let duration: TimeInterval
    let visitCount: Int

    var id: String { title }
}

struct ActivityBlock: Identifiable, Equatable, Sendable {
    let id: String
    let bundleID: String
    let appName: String
    let start: Date
    let end: Date
    let activeDuration: TimeInterval
    let windows: [WindowSegment]
    let sessions: [JournalEvent]
    let edits: [JournalEvent]
    let ocrs: [JournalEvent]

    var spanDuration: TimeInterval {
        max(activeDuration, max(0, end.timeIntervalSince(start)))
    }

    var primaryWindow: String? {
        windows.first?.title
    }

    var allEvents: [JournalEvent] {
        sessions + edits + ocrs
    }

    var primaryDeviceID: String? {
        sessions.compactMap(\.deviceID).first { !$0.isEmpty }
    }

    var primaryDeviceName: String? {
        sessions.compactMap(\.deviceName).first { !$0.isEmpty }
    }

    /// Clean single-line preview of what the user actually wrote in this block.
    var primaryTypedPreview: String? {
        guard !edits.isEmpty else { return nil }
        // Prefer the most recent substantial edit, or join short ones cleanly.
        let cleaned = edits
            .map { $0.body.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ") }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return nil }
        if cleaned.count == 1 { return cleaned[0] }
        return cleaned.last
    }

    func matches(search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        if appName.localizedCaseInsensitiveContains(query) { return true }
        if windows.contains(where: { $0.title.localizedCaseInsensitiveContains(query) }) { return true }
        if edits.contains(where: { $0.body.localizedCaseInsensitiveContains(query) }) { return true }
        if ocrs.contains(where: { $0.body.localizedCaseInsensitiveContains(query) }) { return true }
        return false
    }
}

struct IdleGap: Identifiable, Equatable, Sendable {
    let id: String
    let start: Date
    let end: Date

    var duration: TimeInterval {
        max(0, end.timeIntervalSince(start))
    }
}

enum TimelineBlock: Identifiable, Equatable, Sendable {
    case activity(ActivityBlock)
    case idle(IdleGap)

    var id: String {
        switch self {
        case .activity(let block): "block:\(block.id)"
        case .idle(let gap): "idle:\(gap.id)"
        }
    }

    var start: Date {
        switch self {
        case .activity(let block): block.start
        case .idle(let gap): gap.start
        }
    }

    var end: Date {
        switch self {
        case .activity(let block): block.end
        case .idle(let gap): gap.end
        }
    }
}

enum TimelineStoryBuilder {
    /// Turns raw journal events into a scannable chronological story of cohesive
    /// app time blocks and explicit idle/away gaps.
    static func build(
        from events: [JournalEvent],
        mergeGap: TimeInterval = 60,
        idleThreshold: TimeInterval = 180,
        trailingNow: Date? = nil,
        newestFirst: Bool = true
    ) -> [TimelineBlock] {
        let activities = events.filter { $0.kind == .activity }.sorted { $0.start < $1.start }
        let edits = events.filter { $0.kind == .edit }.sorted { $0.start < $1.start }
        let ocrs = events.filter { $0.kind == .ocr }.sorted { $0.start < $1.start }

        var editsBySession: [String: [JournalEvent]] = [:]
        var orphanEdits: [JournalEvent] = []
        let sessionIDs = Set(activities.map(\.id))

        for edit in edits {
            if let sid = edit.sessionID, sessionIDs.contains(sid) {
                editsBySession[sid, default: []].append(edit)
            } else {
                orphanEdits.append(edit)
            }
        }

        var ocrsBySession: [String: [JournalEvent]] = [:]
        var orphanOCRs: [JournalEvent] = []
        for ocr in ocrs {
            if let sid = ocr.sessionID, sessionIDs.contains(sid) {
                ocrsBySession[sid, default: []].append(ocr)
            } else {
                orphanOCRs.append(ocr)
            }
        }

        struct MutableBlock {
            let id: String
            let bundleID: String
            var appName: String
            var start: Date
            var end: Date
            var activeDuration: TimeInterval
            var sessions: [JournalEvent]
            var edits: [JournalEvent]
            var ocrs: [JournalEvent]
        }

        var merged: [MutableBlock] = []

        for session in activities {
            let sessionEnd = max(session.start, session.end)
            let sessionEdits = editsBySession[session.id] ?? []
            let sessionOCRs = ocrsBySession[session.id] ?? []
            let appKey = session.bundleID.isEmpty ? session.appName : session.bundleID

            if var last = merged.last {
                let lastKey = last.bundleID.isEmpty ? last.appName : last.bundleID
                let sameDevice = last.sessions.last?.deviceID == session.deviceID
                let gap = session.start.timeIntervalSince(last.end)
                if lastKey == appKey && sameDevice && gap <= mergeGap {
                    last.end = max(last.end, sessionEnd)
                    last.activeDuration += max(0, sessionEnd.timeIntervalSince(session.start))
                    last.sessions.append(session)
                    last.edits.append(contentsOf: sessionEdits)
                    last.ocrs.append(contentsOf: sessionOCRs)
                    if !session.appName.isEmpty { last.appName = session.appName }
                    merged[merged.count - 1] = last
                    continue
                }
            }

            merged.append(MutableBlock(
                id: session.id,
                bundleID: session.bundleID,
                appName: session.appName,
                start: session.start,
                end: sessionEnd,
                activeDuration: max(0, sessionEnd.timeIntervalSince(session.start)),
                sessions: [session],
                edits: sessionEdits,
                ocrs: sessionOCRs
            ))
        }

        // Attach any orphan edits/OCRs to the nearest matching app block within 2 minutes.
        func attachOrphans(_ items: [JournalEvent], isEdit: Bool) {
            for item in items {
                let key = item.bundleID.isEmpty ? item.appName : item.bundleID
                if let idx = merged.firstIndex(where: { block in
                    let blockKey = block.bundleID.isEmpty ? block.appName : block.bundleID
                    return blockKey == key &&
                        item.start >= block.start.addingTimeInterval(-120) &&
                        item.start <= block.end.addingTimeInterval(120)
                }) {
                    if isEdit { merged[idx].edits.append(item) } else { merged[idx].ocrs.append(item) }
                    merged[idx].end = max(merged[idx].end, item.end)
                } else {
                    merged.append(MutableBlock(
                        id: item.id,
                        bundleID: item.bundleID,
                        appName: item.appName,
                        start: item.start,
                        end: max(item.start, item.end),
                        activeDuration: max(0, item.end.timeIntervalSince(item.start)),
                        sessions: [],
                        edits: isEdit ? [item] : [],
                        ocrs: isEdit ? [] : [item]
                    ))
                }
            }
        }

        attachOrphans(orphanEdits, isEdit: true)
        attachOrphans(orphanOCRs, isEdit: false)
        merged.sort { $0.start < $1.start }

        let activityBlocks: [ActivityBlock] = merged.map { block in
            var windowMap: [String: (duration: TimeInterval, count: Int)] = [:]
            for session in block.sessions {
                let title = session.window.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                var entry = windowMap[title] ?? (0, 0)
                entry.duration += session.duration
                entry.count += 1
                windowMap[title] = entry
            }
            let windows = windowMap.map { title, entry in
                WindowSegment(title: title, duration: entry.duration, visitCount: entry.count)
            }.sorted {
                if $0.duration != $1.duration { return $0.duration > $1.duration }
                return $0.visitCount > $1.visitCount
            }

            return ActivityBlock(
                id: block.id,
                bundleID: block.bundleID,
                appName: block.appName,
                start: block.start,
                end: block.end,
                activeDuration: block.activeDuration,
                windows: windows,
                sessions: block.sessions,
                edits: block.edits.sorted { $0.start < $1.start },
                ocrs: block.ocrs.sorted { $0.start < $1.start }
            )
        }

        // Interleave explicit Idle / Away blocks whenever there is a real pause in activity.
        var timeline: [TimelineBlock] = []
        for (index, block) in activityBlocks.enumerated() {
            if index > 0 {
                let previous = activityBlocks[index - 1]
                let gap = block.start.timeIntervalSince(previous.end)
                if gap >= idleThreshold {
                    timeline.append(.idle(IdleGap(
                        id: "\(Int(previous.end.timeIntervalSince1970))-\(Int(block.start.timeIntervalSince1970))",
                        start: previous.end,
                        end: block.start
                    )))
                }
            }
            timeline.append(.activity(block))
        }

        if let trailingNow, let last = activityBlocks.last {
            let trailingGap = trailingNow.timeIntervalSince(last.end)
            if trailingGap >= idleThreshold {
                timeline.append(.idle(IdleGap(
                    id: "trailing-\(Int(last.end.timeIntervalSince1970))",
                    start: last.end,
                    end: trailingNow
                )))
            }
        }

        return newestFirst ? timeline.reversed() : timeline
    }
}
