import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 快捷面板和全屏聊天页共用的对话内容。
struct AgentChatContentView: View {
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

    var body: some View {
        VStack(spacing: 0) {
            transcript
            Divider()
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
                LazyVStack(alignment: .leading, spacing: 14) {
                    contextCard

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
                .padding(.bottom, 18)
            }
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

    private var contextCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: model.activeTab.isStartPage ? "rectangle.on.rectangle" : "globe")
                    .font(.caption2.weight(.semibold))
                Text("当前页面")
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 6)
                if !model.proxyReady {
                    Label("线路未就绪", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                }
            }
            .foregroundStyle(.secondary)

            Text(pageTitle)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)

            if let url = pageContext.url {
                Text(url.absoluteString)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if !agent.isConfigured {
                Divider().padding(.vertical, 2)
                Label("还没有配置接口，到设置 → 智能体填写地址、密钥和模型名。", systemImage: "key")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(.secondarySystemBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    private var pageTitle: String {
        if !pageContext.title.isEmpty { return pageContext.title }
        return model.activeTab.isStartPage ? "新标签页" : "网页"
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(profiles.active.emoji)
                    .font(.system(size: 30))
                    .frame(width: 52, height: 52)
                    .background(Color.primary.opacity(0.06), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(profiles.active.name)
                        .font(.headline)
                    Text(profiles.active.role)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Text("可以直接问当前网页，也可以让我搜索、打开网址或整理页面内容。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button {
                        send(suggestion)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkle")
                                .font(.caption.weight(.semibold))
                            Text(suggestion)
                                .font(.subheadline)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(agent.isBusy || !agent.isConfigured)
                }
            }
        }
        .padding(.top, 10)
    }

    private var suggestions: [String] {
        if model.activeTab.isStartPage {
            return ["介绍一下澜览能做什么", "帮我查一下资料", "推荐几个适合我的用法"]
        }
        return ["总结当前页面", "这个页面怎么用？", "提取页面里的重点"]
    }

    // MARK: - 输入

    private var composer: some View {
        VStack(spacing: 8) {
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
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 27))
                        .symbolRenderingMode(.hierarchical)
                        .frame(width: 34, height: 34)
                }
                .accessibilityLabel("添加附件")
                .disabled(agent.isBusy)

                TextField("问智能体…", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textInputAutocapitalization(.sentences)
                    .focused($inputFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.bar)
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
                page: pageContext,
                profile: profiles.active,
                memoryLines: memoryLines,
                attachments: payloads,
                proxySpec: model.activeProxySpec,
                proxyExpected: model.proxyExpected,
                proxyReady: model.proxyReady,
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
        HStack(alignment: .top, spacing: 10) {
            if message.role == .user { Spacer(minLength: 36) }

            if message.role != .user {
                Text(roleIcon)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.06), in: Circle())
                    .opacity(message.role == .systemNote ? 0 : 1)
            }

            VStack(alignment: .leading, spacing: 8) {
                if message.role == .assistant, !message.reasoning.isEmpty {
                    AgentReasoningPanel(
                        text: message.reasoning,
                        streaming: message.isStreaming && message.text.isEmpty
                    )
                }

                if message.role == .assistant {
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
                } else {
                    Text(message.text)
                        .font(.body)
                        .foregroundStyle(message.role == .user ? .white : .primary)
                        .textSelection(.enabled)

                    if !message.attachments.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(message.attachments) { item in
                                Label(item.name, systemImage: item.icon)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .opacity(message.role == .user ? 0.9 : 1)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(bubbleBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .frame(maxWidth: message.role == .user ? 300 : 560, alignment: .leading)

            if message.role != .user { Spacer(minLength: 8) }
        }
    }

    private var roleIcon: String {
        message.role == .systemNote ? "info.circle" : "sparkles"
    }

    private var bubbleBackground: Color {
        switch message.role {
        case .user: return Color.accentColor
        case .assistant: return Color(.secondarySystemBackground)
        case .systemNote: return Color.orange.opacity(0.12)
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
