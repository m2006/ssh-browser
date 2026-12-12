import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 快捷面板和全屏聊天页共用的对话内容。
struct AgentChatContentView: View {
    /// 从侧边栏进入时默认不附带当前页面，避免把「聊天页」做成网页侧栏。
    var attachPageByDefault: Bool
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var agent: AgentStore
    @EnvironmentObject private var profiles: AgentProfileStore
    @EnvironmentObject private var memory: AgentMemoryStore
    @State private var draft = ""
    @FocusState private var inputFocused: Bool
    @State private var pageContext = AgentPageContext(title: "", url: nil, text: "")
    @State private var sendTask: Task<Void, Never>?
    @State private var drafts: [AgentAttachmentDraft] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var attachError: String?
    @State private var showVoice = false
    @State private var includePageContext: Bool

    init(attachPageByDefault: Bool = true) {
        self.attachPageByDefault = attachPageByDefault
        _includePageContext = State(initialValue: attachPageByDefault)
    }

    var body: some View {
        VStack(spacing: 0) {
            transcript
            composer
        }
        .background(Color(.systemBackground))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showVoice = true
                } label: {
                    Image(systemName: "phone")
                }
                .accessibilityLabel("语音对话")
                .disabled(!agent.isConfigured)
            }
        }
        .fullScreenCover(isPresented: $showVoice) {
            AgentVoiceView()
                .environmentObject(model)
                .environmentObject(agent)
                .environmentObject(profiles)
                .environmentObject(memory)
        }
        .task {
            pageContext = await model.requestPageContext()
        }
        .onDisappear {
            sendTask?.cancel()
        }
        .photosPicker(
            isPresented: $showPhotos,
            selection: $photoItems,
            maxSelectionCount: 6,
            matching: .images
        )
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            loadPhotos(items)
        }
        .fileImporter(
            isPresented: $showFiles,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                loadFiles(urls)
            case .failure(let error):
                attachError = error.localizedDescription
            }
        }
        .alert("附件读取失败", isPresented: Binding(
            get: { attachError != nil },
            set: { if !$0 { attachError = nil } }
        )) {
            Button("好") { attachError = nil }
        } message: {
            Text(attachError ?? "")
        }
    }

    // MARK: - 对话

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if agent.messages.isEmpty {
                        emptyState
                    } else {
                        ForEach(agent.messages) { message in
                            AgentMessageRow(message: message)
                                .id(message.id)
                        }
                    }

                    if agent.isBusy, agent.messages.last?.isStreaming != true {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在处理…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .id("busy")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: agent.messages) { _, messages in
                guard let last = messages.last?.id else { return }
                proxy.scrollTo(last, anchor: .bottom)
            }
            .onChange(of: agent.isBusy) { _, busy in
                if busy {
                    withAnimation { proxy.scrollTo("busy", anchor: .bottom) }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 28)

            VStack(spacing: 10) {
                Text(profiles.active.emoji)
                    .font(.system(size: 40))
                    .frame(width: 76, height: 76)
                    .background(Color.primary.opacity(0.05), in: Circle())

                Text("有什么可以帮你？")
                    .font(.title3.weight(.semibold))

                Text("我是 \(profiles.active.name)，\(profiles.active.role)。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button {
                        send(suggestion)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: suggestionIcon(suggestion))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(suggestion)
                                .font(.footnote)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
                        .background(
                            Color.primary.opacity(0.035),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(agent.isBusy || !agent.isConfigured)
                }
            }
            .padding(.top, 2)

            if !agent.isConfigured {
                Label("先到设置 → 智能体填写接口和密钥", systemImage: "key")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity)
    }

    private var suggestions: [String] {
        if model.activeTab.isStartPage {
            return ["介绍澜览能做什么", "帮我查资料", "推荐使用方式", "整理一个网页"]
        }
        return ["总结当前页面", "提取页面重点", "这个页面怎么用", "帮我搜索"]
    }

    private func suggestionIcon(_ text: String) -> String {
        if text.contains("总结") || text.contains("提取") { return "text.alignleft" }
        if text.contains("搜索") || text.contains("查") { return "magnifyingglass" }
        if text.contains("页面") || text.contains("网页") { return "globe" }
        return "sparkles"
    }

    // MARK: - 输入

    private var hasRealPage: Bool {
        !model.activeTab.isStartPage
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if hasRealPage {
                HStack {
                    Spacer()
                    contextChip
                }
            }

            if !drafts.isEmpty {
                attachmentStrip
            }

            HStack(alignment: .bottom, spacing: 10) {
                Menu {
                    Button {
                        showPhotos = true
                    } label: {
                        Label("照片", systemImage: "photo")
                    }
                    Button {
                        showFiles = true
                    } label: {
                        Label("文件", systemImage: "doc")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .accessibilityLabel("添加附件")
                .disabled(agent.isBusy)

                TextField("问 \(profiles.active.name)…", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textInputAutocapitalization(.sentences)
                    .focused($inputFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
                    .disabled(agent.isBusy)

                if agent.isBusy {
                    Button {
                        sendTask?.cancel()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 30))
                            .symbolRenderingMode(.hierarchical)
                    }
                    .accessibilityLabel("停止生成")
                } else {
                    Button {
                        send(draft)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 30))
                            .symbolRenderingMode(.hierarchical)
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && drafts.isEmpty)
                    .accessibilityLabel("发送")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(Color(.systemBackground))
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private var contextChip: some View {
        Group {
            if includePageContext {
                HStack(spacing: 5) {
                    Image(systemName: "globe")
                        .font(.caption2.weight(.semibold))
                    Text(hostLabel)
                        .font(.caption)
                        .lineLimit(1)
                    Button {
                        includePageContext = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("不附带当前页面")
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.05), in: Capsule())
            } else {
                Button {
                    includePageContext = true
                } label: {
                    Label("附带当前页面", systemImage: "plus.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var hostLabel: String {
        if let host = model.activeTab.url.host, !host.isEmpty {
            return host
        }
        return "当前页面"
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(drafts) { item in
                    HStack(spacing: 7) {
                        attachmentThumbnail(item)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name)
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                                .frame(maxWidth: 120, alignment: .leading)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(item.byteCount), countStyle: .file))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Button {
                            drafts.removeAll { $0.id == item.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除附件")
                    }
                    .padding(6)
                    .background(
                        Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
            }
        }
        .frame(height: 54)
    }

    @ViewBuilder
    private func attachmentThumbnail(_ item: AgentAttachmentDraft) -> some View {
        if let image = item.thumbnail {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            Image(systemName: item.icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 40, height: 40)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (!text.isEmpty || !drafts.isEmpty), !agent.isBusy else { return }
        let payloads = drafts.map { $0.payload(supportsImages: agent.supportsImages) }
        let prompt = text.isEmpty ? "请看看这些附件。" : text
        drafts = []
        draft = ""
        inputFocused = false
        sendTask?.cancel()
        sendTask = Task {
            if pageContext.title.isEmpty && pageContext.text.isEmpty {
                pageContext = await model.requestPageContext()
            }
            let memoryLines = memory.contextLines(
                host: model.activeTab.url.host,
                server: model.routes.host
            )
            await agent.send(
                userText: prompt,
                page: includePageContext && hasRealPage
                    ? pageContext
                    : AgentPageContext(title: "", url: nil, text: ""),
                profile: profiles.active,
                memoryLines: memoryLines,
                attachments: payloads,
                proxySpec: model.activeProxySpec,
                proxyExpected: model.proxyExpected,
                proxyReady: model.routes.isReady(for: model.activeTab.url.host),
                perform: { action in
                    await model.performAgentAction(action)
                }
            )
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        Task { @MainActor in
            for (index, item) in items.enumerated() {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        attachError = "读不出这张照片。"
                        continue
                    }
                    if let draft = AgentAttachmentLoader.imageDraft(
                        data: data,
                        name: "照片 \(drafts.count + 1)"
                    ) {
                        drafts.append(draft)
                    } else {
                        attachError = "第 \(index + 1) 张照片格式不支持。"
                    }
                } catch {
                    attachError = error.localizedDescription
                }
            }
            photoItems = []
        }
    }

    private func loadFiles(_ urls: [URL]) {
        Task { @MainActor in
            for url in urls {
                do {
                    let draft = try AgentAttachmentLoader.fileDraft(url: url)
                    drafts.append(draft)
                } catch {
                    attachError = error.localizedDescription
                }
            }
        }
    }
}

/// 顶栏 ✨ 打开的快捷面板：保留页面上下文，不盖满整屏。
struct AgentQuickPanelView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var agent: AgentStore
    @EnvironmentObject private var profiles: AgentProfileStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AgentChatContentView()
                .navigationTitle(profiles.active.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("完成") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button {
                                agent.clearConversation()
                            } label: {
                                Label("新对话", systemImage: "square.and.pencil")
                            }
                            Button {
                                dismiss()
                                openHome(after: 0.3)
                            } label: {
                                Label("人格与记忆", systemImage: "person.crop.circle")
                            }
                            Button {
                                dismiss()
                                openSettings(after: 0.3)
                            } label: {
                                Label("设置", systemImage: "gearshape")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("更多")
                    }
                }
        }
        .preferredColorScheme(model.preferredColorScheme)
    }

    private func openHome(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            model.showAgentHome = true
        }
    }

    private func openSettings(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            model.showSettings = true
        }
    }
}

// MARK: - 消息

private struct AgentMessageRow: View {
    let message: AgentChatMessage

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 44)
                VStack(alignment: .leading, spacing: 6) {
                    Text(message.text)
                        .font(.body)
                        .foregroundStyle(.white)
                        .textSelection(.enabled)

                    if !message.attachments.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(message.attachments) { item in
                                Label(item.name, systemImage: item.icon)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .opacity(0.9)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                if !message.reasoning.isEmpty {
                    AgentReasoningPanel(
                        text: message.reasoning,
                        streaming: message.isStreaming && message.text.isEmpty
                    )
                }

                if message.text.isEmpty && message.isStreaming {
                    Text("…")
                        .font(.body)
                        .foregroundStyle(.secondary)
                } else {
                    AgentMarkdownView(text: message.text)
                }

                if message.isStreaming {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("输出中…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if message.failed {
                    Label("这次没有完整回复", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .systemNote:
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.caption)
                Text(message.text)
                    .font(.footnote)
                    .textSelection(.enabled)
            }
            .foregroundStyle(.secondary)
            .padding(.vertical, 2)
        }
    }
}

private struct AgentReasoningPanel: View {
    let text: String
    let streaming: Bool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain")
                        .font(.caption)
                    Text(streaming ? "正在思考…" : "思考过程")
                        .font(.caption.weight(.medium))
                    Spacer(minLength: 8)
                    Text(expanded ? "收起" : "展开")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if expanded {
                ScrollView(showsIndicators: false) {
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
