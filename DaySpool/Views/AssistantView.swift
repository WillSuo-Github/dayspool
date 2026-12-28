import SwiftUI

struct AssistantView: View {
    @Bindable var model: DaySpoolModel
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isComposerFocused: Bool
    @State private var inputText = ""
    @State private var focusedIndex = 0
    @State private var showListMode = false
    @State private var showingRulesSheet = false
    @State private var confirmingSelection: (itemID: String, tagID: String)?
    @State private var showEntrance = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle()
                .fill(DaySpoolPalette.hairline(for: colorScheme))
                .frame(height: 0.75)

            ZStack(alignment: .bottom) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            if !model.clarifications.isEmpty {
                                triageSection
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                                    .staggeredCardEntrance(isShowing: showEntrance, index: 0, baseOffset: 16, offsetIncrement: 14)
                            }

                            chatSection
                                .staggeredCardEntrance(isShowing: showEntrance, index: model.clarifications.isEmpty ? 0 : 1, baseOffset: 16, offsetIncrement: 14)

                            Color.clear.frame(height: 24).id("chat-bottom")
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 22)
                        .frame(maxWidth: 840, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .onChange(of: model.assistantMessages.count) {
                        withAnimation(DaySpoolMotion.stateChange) {
                            proxy.scrollTo("chat-bottom", anchor: .bottom)
                        }
                    }
                }

                if let toast = model.lastClarificationToast {
                    undoToastBar(toast)
                        .padding(.bottom, 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(DaySpoolMotion.toastEnter, value: model.lastClarificationToast)
            .animation(DaySpoolMotion.stateChange, value: model.clarifications.map(\.id))

            Rectangle()
                .fill(DaySpoolPalette.hairline(for: colorScheme))
                .frame(height: 0.75)
            composerBar
        }
        .background(DaySpoolPalette.canvasBackground(for: colorScheme).ignoresSafeArea())
        .navigationTitle("Assistant")
        .sheet(isPresented: $showingRulesSheet) {
            TimeAuditRulesSheet(model: model)
                .dayspoolAppTypography()
        }
        .onAppear {
            model.refreshTimeAuditAnalytics()
        }
        .task {
            guard !showEntrance else { return }
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled else { return }
            showEntrance = true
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
                HStack(spacing: 9) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(DaySpoolPalette.subtleSurface(for: colorScheme))
                            Capsule()
                                .fill(DaySpoolPalette.primaryInk(for: colorScheme).opacity(0.62))
                                .frame(width: max(4, geo.size.width * CGFloat(pct) / 100.0))
                        }
                    }
                    .frame(width: 60, height: 5)
                    .animation(DaySpoolMotion.stateChange, value: pct)

                    Text("\(pct)% classified · 14d")
                        .font(.dayspool(size: 12, weight: .medium))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Local Time Audit")
                    .font(.dayspool(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                model.askAssistantProactiveScan()
            } label: {
                Label("AI Scan", systemImage: "sparkles")
            }
            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
            .controlSize(.small)
            .disabled(model.assistantSending || !model.isProviderReady)
            .help("Ask the local AI to scan unclassified items and ask clarifying questions")

            Button {
                showingRulesSheet = true
            } label: {
                Label("Rules (\(model.timeAuditConfig.rules.count))", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
            .controlSize(.small)

            if !model.assistantMessages.isEmpty {
                Button {
                    withAnimation(DaySpoolMotion.stateChange) {
                        model.clearAssistantChat()
                    }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                .controlSize(.small)
                .disabled(model.assistantSending)
                .help("Clear chat history")
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
    }

    // MARK: - Focused Triage Deck

    private var triageSection: some View {
        let items = model.clarifications
        let safeIndex = min(max(0, focusedIndex), max(0, items.count - 1))

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("CLARIFY")
                    .font(.dayspool(size: 10.5, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(.secondary)
                Text("\(items.count) pending")
                    .font(.dayspool(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.tertiary)

                Spacer()

                if !showListMode && items.count > 1 {
                    HStack(spacing: 2) {
                        Button {
                            withAnimation(DaySpoolMotion.stateChange) {
                                focusedIndex = (safeIndex - 1 + items.count) % items.count
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.dayspool(size: 10.5, weight: .semibold))
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Text("\(safeIndex + 1) / \(items.count)")
                            .font(.dayspool(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36)

                        Button {
                            withAnimation(DaySpoolMotion.stateChange) {
                                focusedIndex = (safeIndex + 1) % items.count
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.dayspool(size: 10.5, weight: .semibold))
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundStyle(.secondary)
                }

                if items.count > 1 {
                    Button(showListMode ? "Focus View" : "List All") {
                        withAnimation(DaySpoolMotion.stateChange) {
                            showListMode.toggle()
                        }
                    }
                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                    .controlSize(.mini)
                }
            }

            if showListMode {
                SurfaceCard(padding: 0, cornerRadius: DaySpoolRadius.panel) {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                            triageRowContent(item)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 15)
                                .transition(.asymmetric(
                                    insertion: .opacity,
                                    removal: .move(edge: .trailing).combined(with: .opacity)
                                ))
                            if idx < items.count - 1 {
                                Rectangle()
                                    .fill(DaySpoolPalette.hairline(for: colorScheme))
                                    .frame(height: 0.75)
                                    .padding(.leading, 18)
                            }
                        }
                    }
                }
            } else if items.indices.contains(safeIndex) {
                let current = items[safeIndex]
                SurfaceCard(padding: 18, cornerRadius: DaySpoolRadius.panel, elevated: true) {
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
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 11) {
                AppIconView(bundleID: item.bundleID, appName: item.appName, size: 26)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: item.title)
                            .font(.dayspool(size: 14, weight: .semibold))
                            .tracking(-0.15)
                            .lineLimit(1)
                        Text("·")
                            .foregroundStyle(.quaternary)
                        Text(verbatim: item.subtitle)
                            .font(.dayspool(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if item.kind == .unclassifiedProject && !item.sampleWindow.isEmpty && item.sampleWindow != item.title {
                        Text(verbatim: item.sampleWindow)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else if item.kind == .blackBoxSession {
                        Text("Black-box session · tags this time block only")
                            .font(.dayspool(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer(minLength: 8)

                Button("Skip") {
                    withAnimation(DaySpoolMotion.stateChange) {
                        model.dismissClarification(item)
                    }
                }
                .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                .controlSize(.mini)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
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
        withAnimation(DaySpoolMotion.press) {
            confirmingSelection = (item.id, tag.id)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(130))
            withAnimation(DaySpoolMotion.stateChange) {
                confirmingSelection = nil
                model.resolveClarification(item, withTag: tag)
            }
        }
    }

    private func undoToastBar(_ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.dayspool(size: 12.5))
                .foregroundStyle(DaySpoolPalette.primaryInk(for: colorScheme))
            Text(verbatim: text)
                .font(.dayspool(size: 12, weight: .medium))
                .lineLimit(1)
            if model.canUndoClarification {
                Rectangle()
                    .fill(DaySpoolPalette.hairlineStrong(for: colorScheme))
                    .frame(width: 0.75, height: 12)
                Button("Undo") {
                    withAnimation(DaySpoolMotion.stateChange) {
                        model.undoLastClarification()
                    }
                }
                .buttonStyle(.plain)
                .font(.dayspool(size: 12, weight: .semibold))
                .foregroundStyle(DaySpoolPalette.primaryInk(for: colorScheme))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8.5)
        .background(DaySpoolPalette.elevatedSurface(for: colorScheme), in: Capsule())
        .overlay(Capsule().strokeBorder(DaySpoolPalette.hairlineStrong(for: colorScheme), lineWidth: DaySpoolRadius.hairline))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.34 : 0.10), radius: 14, y: 5)
    }

    // MARK: - Editorial Chat Workspace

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
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text("\(model.activeProviderLabel) is thinking…")
                        .font(.dayspool(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(DaySpoolPalette.surfaceBackground(for: colorScheme), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                }
                .overlay {
                    DaySpoolShimmerSweep()
                        .clipShape(Capsule())
                }
            }

            if let error = model.assistantError {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(DaySpoolPalette.warningInk(for: colorScheme))
                    Text(error)
                        .font(.dayspool(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Dismiss") { model.assistantError = nil }
                        .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                        .controlSize(.mini)
                }
                .padding(12)
                .background(
                    DaySpoolPalette.warmAmber.opacity(colorScheme == .dark ? 0.14 : 0.09),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(DaySpoolPalette.warmAmber.opacity(0.28), lineWidth: DaySpoolRadius.hairline)
                }
            }
        }
    }

    private var emptyChatState: some View {
        let prompts: [(icon: String, title: String, detail: String, prompt: String)] = [
            ("questionmark.bubble", "主动问我几个归类问题", "挑出最值得确认的新项目或黑盒时段", "请检查我最近未归类或模糊的项目和时段，主动向我提出 3–5 个最值得确认的分类或归属问题。"),
            ("chart.bar.xaxis", "查看近 7 天时间分布", "按标签和主力项目统计精确时长", "根据我最近 7 天的精确记录，总结每个标签和主力项目各花了多少时间，并指出未归类的主要来源。"),
            ("tag", "把标签改成中文", "主业 / 副业-产品 / 副业-增长 / 投资 / 生活 / 消耗 / 学习", "请把默认标签名称改为中文：主业、副业-产品、副业-增长、投资、生活、消耗、学习。"),
            ("slider.horizontal.3", "检查当前规则与记忆", "列出已有规则，看看有无可合并优化", "列出我当前已经配置好的分类规则和长期偏好记忆，看看有没有可以合并或优化的。")
        ]

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("ASSISTANT")
                    .font(.dayspool(size: 10.5, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(model.activeProviderLabel)
                    .font(.dayspool(size: 11.5))
                    .foregroundStyle(.tertiary)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12)], spacing: 12) {
                ForEach(Array(prompts.enumerated()), id: \.element.title) { idx, item in
                    AssistantPromptCard(
                        icon: item.icon,
                        title: item.title,
                        detail: item.detail,
                        disabled: model.assistantSending || !model.isProviderReady
                    ) {
                        model.sendAssistantMessage(item.prompt)
                    }
                    .staggeredCardEntrance(isShowing: showEntrance, index: idx + 1, baseOffset: 16, offsetIncrement: 10, delayStep: 0.03)
                }
            }
        }
        .padding(.top, 2)
    }

    private func chatBubble(_ message: AssistantChatMessage) -> some View {
        let isUser = message.role == .user
        return HStack(alignment: .top) {
            if isUser { Spacer(minLength: 90) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 5) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(verbatim: message.text)
                        .font(.dayspool(size: 13.5))
                        .lineSpacing(4.5)
                        .textSelection(.enabled)
                        .foregroundStyle(isUser ? DaySpoolPalette.primaryInkInverse(for: colorScheme) : .primary)

                    if !message.appliedSummaries.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(message.appliedSummaries, id: \.self) { summary in
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.dayspool(size: 10.5))
                                        .foregroundStyle(.secondary)
                                    Text(verbatim: summary)
                                        .font(.dayspool(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.top, 2)
                    }

                    if !message.followUps.isEmpty {
                        Rectangle()
                            .fill(DaySpoolPalette.hairline(for: colorScheme))
                            .frame(height: 0.75)

                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(message.followUps) { fu in
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(verbatim: fu.question)
                                        .font(.dayspool(size: 13, weight: .medium))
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
                .padding(.horizontal, 15)
                .padding(.vertical, 11)
                .background(
                    isUser
                        ? DaySpoolPalette.primaryInk(for: colorScheme)
                        : DaySpoolPalette.surfaceBackground(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay {
                    if !isUser {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                    }
                }
                .shadow(
                    color: .black.opacity(colorScheme == .dark ? 0.18 : 0.035),
                    radius: 4,
                    y: 1.5
                )

                Text(message.createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.dayspool(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.quaternary)
                    .padding(.horizontal, 4)
            }

            if !isUser { Spacer(minLength: 40) }
        }
    }

    // MARK: - Composer Bar

    private var composerBar: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return HStack(alignment: .bottom, spacing: 10) {
            TextField(
                model.isProviderReady
                    ? "Ask about your time, classify projects, or add a preference…"
                    : "Configure an AI provider in Settings → AI Reports to chat",
                text: $inputText,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.dayspool(size: 13.5))
            .lineLimit(1...4)
            .focused($isComposerFocused)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(DaySpoolPalette.surfaceBackground(for: colorScheme), in: shape)
            .overlay {
                shape.strokeBorder(
                    isComposerFocused
                        ? DaySpoolPalette.primaryInk(for: colorScheme).opacity(0.42)
                        : DaySpoolPalette.hairline(for: colorScheme),
                    lineWidth: isComposerFocused ? 1.0 : DaySpoolRadius.hairline
                )
            }
            .animation(DaySpoolMotion.hover, value: isComposerFocused)
            .disabled(model.assistantSending || !model.isProviderReady)
            .onSubmit {
                submitCurrentInput()
            }

            Button {
                submitCurrentInput()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.dayspool(size: 13.5, weight: .bold))
                    .foregroundStyle(
                        canSend
                            ? DaySpoolPalette.primaryInkInverse(for: colorScheme)
                            : .secondary
                    )
                    .frame(width: 34, height: 34)
                    .background(
                        canSend
                            ? DaySpoolPalette.primaryInk(for: colorScheme)
                            : DaySpoolPalette.subtleSurface(for: colorScheme),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .animation(DaySpoolMotion.stateChange, value: canSend)
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .frame(maxWidth: 884)
        .frame(maxWidth: .infinity)
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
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

// MARK: - Hover-Lifted Prompt Card

private struct AssistantPromptCard: View {
    let icon: String
    let title: String
    let detail: String
    let disabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 11) {
                DaySpoolIconTile(systemImage: icon, size: .compact)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.dayspool(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(detail)
                        .font(.dayspool(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .daySpoolCardRim(isSelected: false, isHovered: isHovered && !disabled, cornerRadius: 12)
            .daySpoolHoverLift(isHovered: isHovered && !disabled, scale: 1.012)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Quiet Monochrome Tag Chip with Subtle Color Dot & Spring Press

private struct QuietTagButton: View {
    let tag: ActivityTag
    var labelOverride: String? = nil
    var isConfirming: Bool = false
    var isHighlighted: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isConfirming {
                    Image(systemName: "checkmark")
                        .font(.dayspool(size: 9.5, weight: .bold))
                        .foregroundStyle(DaySpoolPalette.primaryInkInverse(for: colorScheme))
                } else {
                    Circle()
                        .fill(tag.color.opacity(0.9))
                        .frame(width: 6.5, height: 6.5)
                }
                Text(labelOverride ?? tag.name)
                    .font(.dayspool(size: 12, weight: isConfirming || isHighlighted ? .semibold : .medium))
                    .foregroundStyle(isConfirming ? DaySpoolPalette.primaryInkInverse(for: colorScheme) : .primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(backgroundStyle, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(borderStyle, lineWidth: DaySpoolRadius.hairline)
            }
            .scaleEffect(isConfirming ? 0.95 : 1.0)
            .animation(DaySpoolMotion.hover, value: isHovered)
            .animation(DaySpoolMotion.press, value: isConfirming)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var backgroundStyle: Color {
        if isConfirming { return DaySpoolPalette.primaryInk(for: colorScheme) }
        if isHovered { return DaySpoolPalette.subtleSurfaceStrong(for: colorScheme) }
        if isHighlighted { return DaySpoolPalette.subtleSurfaceStrong(for: colorScheme) }
        return DaySpoolPalette.subtleSurface(for: colorScheme)
    }

    private var borderStyle: Color {
        if isConfirming { return .clear }
        if isHovered { return DaySpoolPalette.hairlineStrong(for: colorScheme) }
        return DaySpoolPalette.hairline(for: colorScheme)
    }
}

// MARK: - Tags, Rules & Memory Manager Sheet

private enum RulesSheetTab: Int, CaseIterable, Identifiable {
    case rules = 0
    case tags = 1
    case memory = 2
    var id: Int { rawValue }
}

struct TimeAuditRulesSheet: View {
    @Bindable var model: DaySpoolModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab: RulesSheetTab = .rules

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
                    .font(.dayspool(size: 16, weight: .bold))
                    .tracking(-0.2)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Rectangle()
                .fill(DaySpoolPalette.hairline(for: colorScheme))
                .frame(height: 0.75)

            DaySpoolSegmentedControl(options: RulesSheetTab.allCases, selection: $selectedTab) { tab in
                switch tab {
                case .rules: "Rules (\(model.timeAuditConfig.rules.count))"
                case .tags: "Tags (\(model.timeAuditConfig.tags.count))"
                case .memory: "Memory & Overrides (\(model.timeAuditConfig.memories.count + model.timeAuditConfig.overrides.count))"
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            switch selectedTab {
            case .rules: rulesTab
            case .tags: tagsTab
            case .memory: memoryTab
            }
        }
        .frame(width: 660, height: 520)
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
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
                .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                .controlSize(.small)
                .disabled(newPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            Rectangle()
                .fill(DaySpoolPalette.hairline(for: colorScheme))
                .frame(height: 0.75)

            if model.timeAuditConfig.rules.isEmpty {
                VStack(spacing: 10) {
                    DaySpoolIconTile(systemImage: "line.3.horizontal.decrease.circle", size: .large)
                    Text("No Classification Rules Yet")
                        .font(.dayspool(size: 14.5, weight: .semibold))
                    Text("Add a rule above or classify items in the Clarify deck.")
                        .font(.dayspool(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(model.timeAuditConfig.rules) { rule in
                            HStack(spacing: 10) {
                                if let tag = model.timeAuditConfig.tag(forID: rule.tagID) {
                                    StatusPill(text: tag.name, tone: .dot(tag.color))
                                } else {
                                    StatusPill(text: rule.tagID, tone: .neutral)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: rule.pattern)
                                        .font(.dayspool(size: 13, weight: .medium))
                                    Text("\(rule.matchType.title)\(rule.bundleFilter.map { " · \($0)" } ?? "")")
                                        .font(.dayspool(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    model.deleteAuditRule(id: rule.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.dayspool(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(DaySpoolPalette.surfaceBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                            }
                        }
                    }
                    .padding(16)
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
                .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                .controlSize(.small)
                .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            Rectangle()
                .fill(DaySpoolPalette.hairline(for: colorScheme))
                .frame(height: 0.75)

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(model.timeAuditConfig.sortedTags) { tag in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(tag.color)
                                .frame(width: 8, height: 8)
                            Text(tag.name)
                                .font(.dayspool(size: 13, weight: .medium))
                            Text(tag.category.title)
                                .font(.dayspool(size: 11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            let count = model.timeAuditConfig.rules.filter { $0.tagID == tag.id }.count
                            Text("\(count) rules")
                                .font(.dayspool(size: 11.5))
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)
                            if model.timeAuditConfig.tags.count > 1 {
                                Button(role: .destructive) {
                                    model.deleteAuditTag(id: tag.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.dayspool(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(DaySpoolPalette.surfaceBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                        }
                    }
                }
                .padding(16)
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
                .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                .controlSize(.small)
                .disabled(newMemoryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            Rectangle()
                .fill(DaySpoolPalette.hairline(for: colorScheme))
                .frame(height: 0.75)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("AI REPORT PREFERENCES & BOUNDARIES")
                            .font(.dayspool(size: 10, weight: .semibold))
                            .tracking(0.8)
                            .foregroundStyle(.secondary)

                        if model.timeAuditConfig.memories.isEmpty {
                            Text("No saved preferences yet. Add one above or tell the AI Assistant in chat.")
                                .font(.dayspool(size: 12))
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(model.timeAuditConfig.memories) { mem in
                                HStack {
                                    Text(verbatim: mem.text)
                                        .font(.dayspool(size: 13))
                                    Spacer()
                                    Button(role: .destructive) {
                                        model.deleteAuditMemory(id: mem.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.dayspool(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(DaySpoolPalette.surfaceBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("TAGGED BLACK-BOX TIME BLOCKS")
                            .font(.dayspool(size: 10, weight: .semibold))
                            .tracking(0.8)
                            .foregroundStyle(.secondary)

                        if model.timeAuditConfig.overrides.isEmpty {
                            Text("No manual time-block overrides yet.")
                                .font(.dayspool(size: 12))
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(model.timeAuditConfig.overrides) { ov in
                                HStack(spacing: 10) {
                                    if let tag = model.timeAuditConfig.tag(forID: ov.tagID) {
                                        StatusPill(text: tag.name, tone: .dot(tag.color))
                                    }
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("\(ov.start.formatted(date: .abbreviated, time: .shortened)) – \(ov.end.formatted(date: .omitted, time: .shortened))")
                                            .font(.dayspool(size: 12, weight: .medium))
                                            .monospacedDigit()
                                        if let note = ov.note, !note.isEmpty {
                                            Text(verbatim: note)
                                                .font(.dayspool(size: 11))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Button(role: .destructive) {
                                        model.deleteAuditOverride(id: ov.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.dayspool(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(DaySpoolPalette.surfaceBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
        }
    }
}
