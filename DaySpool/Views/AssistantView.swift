import SwiftUI

struct AssistantView: View {
    @Bindable var model: DaySpoolModel
    @State private var inputText = ""
    @State private var focusedIndex = 0
    @State private var showListMode = false
    @State private var showingRulesSheet = false
    @State private var confirmingSelection: (itemID: String, tagID: String)?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            ZStack(alignment: .bottom) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if !model.clarifications.isEmpty {
                                triageSection
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }

                            chatSection
                            Color.clear.frame(height: 16).id("chat-bottom")
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 18)
                        .frame(maxWidth: 820, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .onChange(of: model.assistantMessages.count) {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("chat-bottom", anchor: .bottom)
                        }
                    }
                }

                if let toast = model.lastClarificationToast {
                    undoToastBar(toast)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.24), value: model.lastClarificationToast)
            .animation(.snappy(duration: 0.26), value: model.clarifications.map(\.id))

            Divider()
            composerBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Assistant")
        .sheet(isPresented: $showingRulesSheet) {
            TimeAuditRulesSheet(model: model)
        }
        .onAppear {
            model.refreshTimeAuditAnalytics()
        }
        .onChange(of: model.clarifications.count) { _, newCount in
            if newCount == 0 {
                focusedIndex = 0
            } else if focusedIndex >= newCount {
                focusedIndex = max(0, newCount - 1)
            }
        }
    }

    // MARK: - Quiet Single Top Bar

    private var topBar: some View {
        HStack(spacing: 12) {
            if model.recent14dBreakdown.totalSeconds > 0 {
                let pct = model.recent14dBreakdown.classifiedPercentage
                HStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(Color.primary.opacity(0.45))
                                .frame(width: max(4, geo.size.width * CGFloat(pct) / 100.0))
                        }
                    }
                    .frame(width: 52, height: 5)

                    Text("\(pct)% classified · 14d")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Local Time Audit")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                model.askAssistantProactiveScan()
            } label: {
                Label("AI Scan", systemImage: "sparkles")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.assistantSending || !model.isProviderReady)
            .help("Ask the local AI to scan unclassified items and ask clarifying questions")

            Button {
                showingRulesSheet = true
            } label: {
                Label("Rules (\(model.timeAuditConfig.rules.count))", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if !model.assistantMessages.isEmpty {
                Button {
                    model.clearAssistantChat()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.assistantSending)
                .help("Clear chat history")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Focused Triage Deck (Monochrome, Instant Feedback)

    private var triageSection: some View {
        let items = model.clarifications
        let safeIndex = min(max(0, focusedIndex), max(0, items.count - 1))

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Clarify")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(items.count) pending")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)

                Spacer()

                if !showListMode && items.count > 1 {
                    HStack(spacing: 2) {
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                focusedIndex = (safeIndex - 1 + items.count) % items.count
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.caption2.weight(.semibold))
                                .frame(width: 22, height: 20)
                        }
                        .buttonStyle(.borderless)

                        Text("\(safeIndex + 1) / \(items.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 34)

                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                focusedIndex = (safeIndex + 1) % items.count
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .frame(width: 22, height: 20)
                        }
                        .buttonStyle(.borderless)
                    }
                    .foregroundStyle(.secondary)
                }

                if items.count > 1 {
                    Button(showListMode ? "Focus View" : "List All") {
                        withAnimation(.snappy(duration: 0.22)) {
                            showListMode.toggle()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            if showListMode {
                SurfaceCard(padding: 0, cornerRadius: 12) {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                            triageRowContent(item)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 13)
                                .transition(.asymmetric(
                                    insertion: .opacity,
                                    removal: .move(edge: .trailing).combined(with: .opacity)
                                ))
                            if idx < items.count - 1 {
                                Divider().padding(.leading, 16)
                            }
                        }
                    }
                }
            } else if items.indices.contains(safeIndex) {
                let current = items[safeIndex]
                SurfaceCard(padding: 16, cornerRadius: 12) {
                    triageRowContent(current)
                        .id(current.id)
                        .transition(.asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .move(edge: .leading).combined(with: .opacity)
                        ))
                }
            }
        }
    }

    private func triageRowContent(_ item: ClarificationItem) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 10) {
                AppIconView(bundleID: item.bundleID, appName: item.appName, size: 22)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(verbatim: item.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("·")
                            .foregroundStyle(.quaternary)
                        Text(verbatim: item.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if item.kind == .unclassifiedProject && !item.sampleWindow.isEmpty && item.sampleWindow != item.title {
                        Text(verbatim: item.sampleWindow)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else if item.kind == .blackBoxSession {
                        Text("Black-box session · tags this time block only")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer(minLength: 8)

                Button("Skip") {
                    withAnimation(.snappy(duration: 0.25)) {
                        model.dismissClarification(item)
                    }
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.timeAuditConfig.sortedTags) { tag in
                        let isConfirming = confirmingSelection?.itemID == item.id && confirmingSelection?.tagID == tag.id
                        QuietTagButton(tag: tag, isConfirming: isConfirming) {
                            handleTagSelection(item: item, tag: tag)
                        }
                    }
                }
            }
        }
    }

    private func handleTagSelection(item: ClarificationItem, tag: ActivityTag) {
        guard confirmingSelection == nil else { return }
        withAnimation(.easeOut(duration: 0.12)) {
            confirmingSelection = (item.id, tag.id)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(130))
            withAnimation(.snappy(duration: 0.26, extraBounce: 0.02)) {
                confirmingSelection = nil
                model.resolveClarification(item, withTag: tag)
            }
        }
    }

    private func undoToastBar(_ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: text)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            if model.canUndoClarification {
                Divider().frame(height: 12)
                Button("Undo") {
                    withAnimation(.snappy(duration: 0.22)) {
                        model.undoLastClarification()
                    }
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    // MARK: - Quiet Chat Workspace

    private var chatSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.assistantMessages.isEmpty {
                emptyChatState
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(model.assistantMessages) { message in
                        chatBubble(message)
                    }
                }
            }

            if model.assistantSending {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("\(model.activeProviderLabel) is thinking…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            if let error = model.assistantError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Dismiss") { model.assistantError = nil }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var emptyChatState: some View {
        let prompts: [(title: String, detail: String, prompt: String)] = [
            ("主动问我几个归类问题", "挑出最值得确认的新项目或黑盒时段", "请检查我最近未归类或模糊的项目和时段，主动向我提出 3–5 个最值得确认的分类或归属问题。"),
            ("查看近 7 天时间分布", "按标签和主力项目统计精确时长", "根据我最近 7 天的精确记录，总结每个标签和主力项目各花了多少时间，并指出未归类的主要来源。"),
            ("把标签改成中文", "主业 / 副业-产品 / 副业-增长 / 投资 / 生活 / 消耗 / 学习", "请把默认标签名称改为中文：主业、副业-产品、副业-增长、投资、生活、消耗、学习。"),
            ("检查当前规则与记忆", "列出已有规则，看看有无可合并优化", "列出我当前已经配置好的分类规则和长期偏好记忆，看看有没有可以合并或优化的。")
        ]

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Chat")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(model.activeProviderLabel)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 10)], spacing: 10) {
                ForEach(prompts, id: \.title) { item in
                    Button {
                        model.sendAssistantMessage(item.prompt)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(item.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(model.assistantSending || !model.isProviderReady)
                }
            }
        }
        .padding(.top, 4)
    }

    private func chatBubble(_ message: AssistantChatMessage) -> some View {
        let isUser = message.role == .user
        return HStack(alignment: .top) {
            if isUser { Spacer(minLength: 90) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: message.text)
                        .font(.body)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .foregroundStyle(.primary)

                    if !message.appliedSummaries.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(message.appliedSummaries, id: \.self) { summary in
                                HStack(spacing: 5) {
                                    Image(systemName: "checkmark")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(verbatim: summary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.top, 2)
                    }

                    if !message.followUps.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(message.followUps) { fu in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(verbatim: fu.question)
                                        .font(.callout.weight(.medium))
                                    if let pattern = fu.suggestedPattern, !pattern.isEmpty {
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 6) {
                                                ForEach(model.timeAuditConfig.sortedTags) { tag in
                                                    QuietTagButton(
                                                        tag: tag,
                                                        labelOverride: "\(pattern) → \(tag.name)",
                                                        isHighlighted: tag.id == fu.suggestedTagID
                                                    ) {
                                                        model.quickAddRule(pattern: pattern, tag: tag)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    isUser ? Color.primary.opacity(0.085) : Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(isUser ? 0.04 : 0.07), lineWidth: 1)
                )

                Text(message.createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.quaternary)
            }

            if !isUser { Spacer(minLength: 40) }
        }
    }

    // MARK: - Composer Bar

    private var composerBar: some View {
        HStack(spacing: 10) {
            TextField(
                model.isProviderReady
                    ? "Ask about your time, classify projects, or add a preference…"
                    : "Configure an AI provider in Settings → AI Reports to chat",
                text: $inputText,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .lineLimit(1...4)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
            .disabled(model.assistantSending || !model.isProviderReady)
            .onSubmit {
                submitCurrentInput()
            }

            Button {
                submitCurrentInput()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
            }
            .buttonStyle(.plain)
            .foregroundStyle(canSend ? Color.primary : Color.secondary.opacity(0.35))
            .disabled(!canSend)
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var canSend: Bool {
        !model.assistantSending && model.isProviderReady && !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submitCurrentInput() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, canSend else { return }
        inputText = ""
        model.sendAssistantMessage(trimmed)
    }
}

// MARK: - Quiet Monochrome Tag Chip with Subtle Color Dot & Hover/Press Tactility

private struct QuietTagButton: View {
    let tag: ActivityTag
    var labelOverride: String? = nil
    var isConfirming: Bool = false
    var isHighlighted: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isConfirming {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Circle()
                        .fill(tag.color.opacity(0.85))
                        .frame(width: 6, height: 6)
                }
                Text(labelOverride ?? tag.name)
                    .font(.caption.weight(isConfirming || isHighlighted ? .semibold : .medium))
                    .foregroundStyle(isConfirming ? .white : .primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(backgroundStyle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(borderStyle, lineWidth: 1)
            )
            .scaleEffect(isConfirming ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .animation(.easeOut(duration: 0.12), value: isConfirming)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private var backgroundStyle: Color {
        if isConfirming { return Color.accentColor }
        if isHovered { return Color.primary.opacity(0.11) }
        if isHighlighted { return Color.primary.opacity(0.085) }
        return Color.primary.opacity(0.05)
    }

    private var borderStyle: Color {
        if isConfirming { return Color.clear }
        if isHovered { return Color.primary.opacity(0.18) }
        return Color.primary.opacity(0.08)
    }
}

// MARK: - Tags, Rules & Memory Manager Sheet

struct TimeAuditRulesSheet: View {
    @Bindable var model: DaySpoolModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = 0

    @State private var newPattern = ""
    @State private var newMatchType: ClassificationRule.MatchType = .windowContains
    @State private var newTagID = ""

    @State private var newTagName = ""
    @State private var newTagColor = "blue"
    @State private var newTagCategory: ReportContent.Category = .personal

    @State private var newMemoryText = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Tags, Rules & Memory")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            Divider()

            Picker("", selection: $selectedTab) {
                Text("Rules (\(model.timeAuditConfig.rules.count))").tag(0)
                Text("Tags (\(model.timeAuditConfig.tags.count))").tag(1)
                Text("Memory & Overrides (\(model.timeAuditConfig.memories.count + model.timeAuditConfig.overrides.count))").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            if selectedTab == 0 {
                rulesTab
            } else if selectedTab == 1 {
                tagsTab
            } else {
                memoryTab
            }
        }
        .frame(width: 640, height: 500)
        .onAppear {
            if newTagID.isEmpty {
                newTagID = model.timeAuditConfig.sortedTags.first?.id ?? "work"
            }
        }
    }

    private var rulesTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Keyword, domain, or bundle ID…", text: $newPattern)
                    .textFieldStyle(.roundedBorder)
                Picker("Match", selection: $newMatchType) {
                    ForEach(ClassificationRule.MatchType.allCases, id: \.self) { t in
                        Text(t.title).tag(t)
                    }
                }
                .labelsHidden()
                .frame(width: 145)
                Picker("Tag", selection: $newTagID) {
                    ForEach(model.timeAuditConfig.sortedTags) { tag in
                        Text(tag.name).tag(tag.id)
                    }
                }
                .labelsHidden()
                .frame(width: 135)
                Button("Add") {
                    let trimmed = newPattern.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, let tag = model.timeAuditConfig.tag(forID: newTagID) else { return }
                    model.quickAddRule(pattern: trimmed, tag: tag, matchType: newMatchType)
                    newPattern = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(newPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 10)

            Divider()

            if model.timeAuditConfig.rules.isEmpty {
                ContentUnavailableView(
                    "No Classification Rules Yet",
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("Add a rule above or classify items in the Clarify deck.")
                )
            } else {
                List {
                    ForEach(model.timeAuditConfig.rules) { rule in
                        HStack(spacing: 10) {
                            if let tag = model.timeAuditConfig.tag(forID: rule.tagID) {
                                HStack(spacing: 5) {
                                    Circle().fill(tag.color).frame(width: 6, height: 6)
                                    Text(tag.name).font(.caption.weight(.medium))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                            } else {
                                Text(rule.tagID).font(.caption).foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: rule.pattern)
                                    .font(.callout.weight(.medium))
                                Text("\(rule.matchType.title)\(rule.bundleFilter.map { " · \($0)" } ?? "")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                model.deleteAuditRule(id: rule.id)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private var tagsTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("New tag name…", text: $newTagName)
                    .textFieldStyle(.roundedBorder)
                Picker("Color", selection: $newTagColor) {
                    ForEach(ActivityTag.availableColors, id: \.self) { c in
                        Text(c.capitalized).tag(c)
                    }
                }
                .labelsHidden()
                .frame(width: 95)
                Picker("Group", selection: $newTagCategory) {
                    ForEach(ReportContent.Category.allCases, id: \.self) { cat in
                        Text(cat.title).tag(cat)
                    }
                }
                .labelsHidden()
                .frame(width: 105)
                Button("Add Tag") {
                    let name = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    let slug = name.lowercased().replacingOccurrences(of: " ", with: "-")
                    model.upsertAuditTag(ActivityTag(id: slug, name: name, colorName: newTagColor, category: newTagCategory))
                    newTagName = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 10)

            Divider()

            List {
                ForEach(model.timeAuditConfig.sortedTags) { tag in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(tag.color)
                            .frame(width: 8, height: 8)
                        Text(tag.name)
                            .font(.callout.weight(.medium))
                        Text(tag.category.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        let count = model.timeAuditConfig.rules.filter { $0.tagID == tag.id }.count
                        Text("\(count) rules")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        if model.timeAuditConfig.tags.count > 1 {
                            Button(role: .destructive) {
                                model.deleteAuditTag(id: tag.id)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var memoryTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Add a preference or boundary for AI reports…", text: $newMemoryText)
                    .textFieldStyle(.roundedBorder)
                Button("Remember") {
                    let text = newMemoryText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    model.addAuditMemory(text)
                    newMemoryText = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(newMemoryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 10)

            Divider()

            List {
                Section("AI Report Preferences & Boundaries") {
                    if model.timeAuditConfig.memories.isEmpty {
                        Text("No saved preferences yet. Add one above or tell the AI Assistant in chat.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.timeAuditConfig.memories) { mem in
                            HStack {
                                Text(verbatim: mem.text)
                                    .font(.callout)
                                Spacer()
                                Button(role: .destructive) {
                                    model.deleteAuditMemory(id: mem.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }

                Section("Tagged Black-Box Time Blocks") {
                    if model.timeAuditConfig.overrides.isEmpty {
                        Text("No manual time-block overrides yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.timeAuditConfig.overrides) { ov in
                            HStack {
                                if let tag = model.timeAuditConfig.tag(forID: ov.tagID) {
                                    HStack(spacing: 5) {
                                        Circle().fill(tag.color).frame(width: 6, height: 6)
                                        Text(tag.name).font(.caption.weight(.medium))
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(ov.start.formatted(date: .abbreviated, time: .shortened)) – \(ov.end.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption.monospacedDigit())
                                    if let note = ov.note, !note.isEmpty {
                                        Text(verbatim: note)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    model.deleteAuditOverride(id: ov.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
        }
    }
}
