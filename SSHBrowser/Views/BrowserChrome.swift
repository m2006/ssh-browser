import SwiftUI
import UIKit

struct BrowserChrome: View {
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var addressDraft = ""
    @State private var isEditingAddress = false

    var body: some View {
        ZStack(alignment: .top) {
            LanTheme.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                progressLine
                ZStack {
                    ForEach(model.tabs) { tab in
                        BrowserWebView(
                            tabID: tab.id,
                            url: tab.url,
                            socksPort: model.proxyPort,
                            proxyExpected: model.proxyExpected,
                            command: model.pendingCommand?.tabID == tab.id ? model.pendingCommand?.command : nil,
                            commandNonce: model.commandNonce,
                            onEvent: { event in handle(event, tabID: tab.id) }
                        )
                        .opacity(tab.id == model.activeTabID ? 1 : 0)
                        .allowsHitTesting(tab.id == model.activeTabID)
                    }

                    if !model.sshReady {
                        statusCard(
                            title: "SSH 代理还没有连上",
                            message: "打开设置，填写你自己的服务器并连接。连上后会自动重新打开网页。选了「我的 SSH」时不会直连目标网站。"
                        )
                    } else if case .failed(let message) = model.activeTab.phase {
                        statusCard(title: "网页没有打开", message: message, retry: true)
                    } else if model.activeTab.phase == .loading {
                        ProgressView()
                            .tint(LanTheme.accent)
                            .padding(18)
                            .lanCard()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if model.showFind {
                    findBar
                }
                bottomBar
            }

            if let banner = model.banner {
                Text(banner)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LanTheme.accentInk)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(model.bannerGood ? LanTheme.accent : LanTheme.danger, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.banner)
        .preferredColorScheme(.dark)
        .tint(LanTheme.accent)
        .sheet(isPresented: $model.showTabs) { TabsSheet().environmentObject(model) }
        .sheet(isPresented: $model.showBookmarks) { BookmarksSheet().environmentObject(model) }
        .sheet(isPresented: $model.showHistory) { HistorySheet().environmentObject(model) }
        .sheet(isPresented: $model.showDownloads) { DownloadsSheet().environmentObject(model) }
        .sheet(isPresented: $model.showSettings) { SettingsSheet().environmentObject(model) }
        .sheet(item: shareItem) { item in
            ActivityView(items: [item.url])
        }
        .task {
            addressDraft = model.activeTab.addressText
            await model.routes.autoConnectIfNeeded()
        }
        .onChange(of: model.activeTabID) { _, _ in
            addressDraft = model.activeTab.addressText
            isEditingAddress = false
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await model.routes.autoConnectIfNeeded() }
        }
    }

    private var shareItem: Binding<ShareBox?> {
        Binding(
            get: { model.shareURL.map { ShareBox(url: $0) } },
            set: { model.shareURL = $0?.url }
        )
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(LanTheme.secondary)
                TextField("搜索或输入网址", text: $addressDraft, onCommit: submitAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .foregroundStyle(LanTheme.text)
                    .onTapGesture { isEditingAddress = true }
                if model.activeTab.isLoading {
                    Button {
                        model.issue(.stop)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(LanTheme.secondary)
                    }
                } else if isEditingAddress && !addressDraft.isEmpty {
                    Button {
                        addressDraft = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(LanTheme.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .lanGlassField(radius: 14)

            Button(action: submitAddress) {
                Text("打开")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LanTheme.accentInk)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            }
            .background(LanTheme.accent.opacity(0.95), in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var progressLine: some View {
        GeometryReader { geo in
            let width = geo.size.width * (model.activeTab.isLoading ? max(0.05, model.activeTab.estimatedProgress) : 0)
            Rectangle()
                .fill(LanTheme.accent.opacity(model.activeTab.isLoading ? 0.9 : 0))
                .frame(width: width, height: 2)
                .animation(.easeOut(duration: 0.15), value: model.activeTab.estimatedProgress)
        }
        .frame(height: 2)
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            barButton("chevron.backward", enabled: model.activeTab.canGoBack) { model.issue(.goBack) }
            barButton("chevron.forward", enabled: model.activeTab.canGoForward) { model.issue(.goForward) }
            barButton("arrow.clockwise") {
                model.updateActive { $0.phase = .loading }
                model.issue(.reload)
            }
            barButton(model.bookmarks.contains(url: model.activeTab.url.absoluteString) ? "bookmark.fill" : "bookmark") {
                model.toggleBookmark()
            }
            Menu {
                Button("新标签") { model.newTab() }
                Button("标签页（\(model.tabs.count)）") { model.showTabs = true }
                Button("书签") { model.showBookmarks = true }
                Button("历史") { model.showHistory = true }
                Button("下载") { model.showDownloads = true }
                Divider()
                Button(model.activeTab.translated ? "恢复原文" : "翻译成中文") {
                    if model.activeTab.translated {
                        model.issue(.restoreOriginal)
                    } else {
                        model.issue(.translateToChinese)
                    }
                }
                Button("页内查找") { model.showFind = true }
                Button("分享链接") { model.shareURL = model.activeTab.url }
                Divider()
                Button("设置") { model.showSettings = true }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(LanTheme.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 4)
        .lanGlassPanel(radius: 20)
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private var findBar: some View {
        HStack(spacing: 8) {
            TextField("在页面中查找", text: Binding(
                get: { model.activeTab.findText },
                set: { value in model.updateActive { $0.findText = value } }
            ))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(10)
            .lanGlassField(radius: 12)
            Button("查找") { model.issue(.find(model.activeTab.findText)) }
                .buttonStyle(QuietButtonStyle())
                .frame(width: 72)
            Button("关闭") {
                model.issue(.clearFind)
                model.showFind = false
            }
            .foregroundStyle(LanTheme.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func barButton(_ system: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(enabled ? LanTheme.text : LanTheme.tertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .disabled(!enabled)
    }

    private func submitAddress() {
        isEditingAddress = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        model.openAddress(addressDraft)
        addressDraft = model.activeTab.addressText
    }

    private func statusCard(title: String, message: String, retry: Bool = false) -> some View {
        VStack(spacing: 10) {
            Text(title)
                .font(.headline)
                .foregroundStyle(LanTheme.text)
            Text(message)
                .font(.footnote)
                .foregroundStyle(LanTheme.secondary)
                .multilineTextAlignment(.center)
            if retry {
                Button("重新打开") {
                    model.updateActive { $0.phase = .loading }
                    model.issue(.reload)
                }
                .buttonStyle(QuietButtonStyle())
            }
        }
        .padding(18)
        .frame(maxWidth: 320)
        .lanCard()
    }

    private func handle(_ event: BrowserWebView.WebViewEvent, tabID: UUID) {
        switch event {
        case .phase(let phase):
            model.updateTab(id: tabID) { $0.phase = phase }
        case .title(let title):
            model.updateTab(id: tabID) { $0.title = title.isEmpty ? $0.title : title }
        case .url(let url):
            model.updateTab(id: tabID) {
                $0.url = url
                if tabID == model.activeTabID && !isEditingAddress {
                    $0.addressText = url.absoluteString
                    addressDraft = url.absoluteString
                }
            }
        case .loading(let loading, let progress):
            model.updateTab(id: tabID) {
                $0.isLoading = loading
                $0.estimatedProgress = progress
            }
        case .nav(let canBack, let canForward):
            model.updateTab(id: tabID) {
                $0.canGoBack = canBack
                $0.canGoForward = canForward
            }
        case .history(let title, let url):
            model.history.record(title: title, url: url)
        case .download(let item):
            model.downloads.add(
                fileName: item.fileName,
                sourceURL: item.sourceURL,
                localURL: URL(fileURLWithPath: item.localPath),
                byteCount: item.byteCount
            )
            model.flash("已下载 \(item.fileName)", good: true)
        case .toast(let text, let good):
            model.flash(text, good: good)
        case .translated(let flag):
            model.updateTab(id: tabID) { $0.translated = flag }
        }
    }
}

private struct ShareBox: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct ActivityView: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
