import SwiftUI
import UniformTypeIdentifiers

struct PluginSettingsView: View {
    @EnvironmentObject private var plugins: PluginStore
    @State private var showImporter = false

    private var importTypes: [UTType] {
        var types: [UTType] = [.json, .zip, .plainText]
        if let js = UTType(filenameExtension: "js") { types.append(js) }
        if let userjs = UTType(filenameExtension: "user.js") { types.append(userjs) }
        if let css = UTType(filenameExtension: "css") { types.append(css) }
        if let crx = UTType(filenameExtension: "crx") { types.append(crx) }
        return types
    }

    var body: some View {
        List {
            Section {
                Button {
                    showImporter = true
                } label: {
                    Label("导入插件文件…", systemImage: "plus.circle")
                }
            } footer: {
                Text("支持 .user.js / .js、.css、Safari 拦截规则 .json、简易广告规则列表，以及 Chrome/Edge 扩展的 .zip / .crx（只运行 content_scripts）。")
            }

            if let err = plugins.lastError, !err.isEmpty {
                Section {
                    Text(err).foregroundStyle(.red).font(.footnote)
                }
            }

            Section {
                if plugins.plugins.isEmpty {
                    Text("还没有安装插件")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(plugins.plugins) { plugin in
                        NavigationLink {
                            PluginDetailView(pluginID: plugin.id)
                                .environmentObject(plugins)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(plugin.name)
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { plugin.enabled },
                                        set: { plugins.setEnabled(id: plugin.id, enabled: $0) }
                                    ))
                                    .labelsHidden()
                                }
                                Text(plugin.kind.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if !plugin.supportsInjection {
                                    Text("已导入，但没有可执行的内容脚本")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                plugins.remove(id: plugin.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            } header: {
                Text("已安装")
            }
        }
        .lanFormBackground()
        .toggleStyle(SwitchToggleStyle(tint: LanTheme.toggleOn))
        .navigationTitle("插件")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: importTypes, allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task { await plugins.importFile(from: url) }
            case .failure(let error):
                plugins.lastError = error.localizedDescription
            }
        }
    }
}

struct PluginDetailView: View {
    @EnvironmentObject private var plugins: PluginStore
    var pluginID: UUID

    private var plugin: InstalledPlugin? {
        plugins.plugins.first(where: { $0.id == pluginID })
    }

    var body: some View {
        Form {
            if let plugin {
                Section("概要") {
                    LabeledContent("名称") { Text(plugin.name) }
                    LabeledContent("类型") { Text(plugin.kind.title) }
                    if let version = plugin.version {
                        LabeledContent("版本") { Text(version) }
                    }
                    LabeledContent("来源") { Text(plugin.sourceFileName).lineLimit(2) }
                    Toggle("启用", isOn: Binding(
                        get: { plugin.enabled },
                        set: { plugins.setEnabled(id: plugin.id, enabled: $0) }
                    ))
                }
                if let detail = plugin.detail, !detail.isEmpty {
                    Section("说明") { Text(detail) }
                }
                Section("实际能力") {
                    if plugin.supportsInjection {
                        switch plugin.kind {
                        case .userScript: Text("会按 @match / @include / @exclude / @run-at 注入网页。")
                        case .userStyle: Text("会把 CSS 注入到匹配网页。")
                        case .chromeExtension: Text("会注入扩展包里的 content_scripts（JS/CSS）。")
                        case .contentRuleList: Text("会编译为 WKContentRuleList 并拦截/隐藏匹配资源。")
                        }
                    } else {
                        Text("没有可注入内容，启用后也不会改网页。")
                            .foregroundStyle(.orange)
                    }
                }
                if !plugin.unsupportedNotes.isEmpty {
                    Section("做不到的部分") {
                        ForEach(plugin.unsupportedNotes, id: \.self) { note in
                            Text("• " + note)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if !plugin.matches.isEmpty {
                    Section("匹配") {
                        ForEach(plugin.matches, id: \.self) { Text($0).font(.footnote) }
                    }
                }
                Button("删除插件", role: .destructive) {
                    plugins.remove(id: plugin.id)
                }
            } else {
                Text("插件已删除")
            }
        }
        .navigationTitle("插件详情")
        .navigationBarTitleDisplayMode(.inline)
    }
}
