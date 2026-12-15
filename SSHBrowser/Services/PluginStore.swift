import Foundation
import WebKit
import zlib


enum PluginKind: String, Codable, CaseIterable, Identifiable {
    case userScript
    case userStyle
    case chromeExtension
    case contentRuleList
    var id: String { rawValue }
    var title: String {
        switch self {
        case .userScript: return "用户脚本"
        case .userStyle: return "用户样式"
        case .chromeExtension: return "扩展包（内容脚本）"
        case .contentRuleList: return "内容拦截规则"
        }
    }
}

enum PluginRunAt: String, Codable {
    case documentStart = "document-start"
    case documentEnd = "document-end"
    case documentIdle = "document-idle"
    var wkInjection: WKUserScriptInjectionTime {
        switch self {
        case .documentStart: return .atDocumentStart
        case .documentEnd, .documentIdle: return .atDocumentEnd
        }
    }
}

struct PluginAsset: Codable, Equatable {
    var relativePath: String
    var kind: String
    /// 扩展包里这一组 content_scripts 自己的匹配规则。nil 表示沿用插件级规则（旧数据、用户脚本）。
    var matches: [String]? = nil
    var excludes: [String]? = nil
    var runAt: PluginRunAt? = nil
    /// 这一组是否只注入主框架。nil 表示沿用旧行为（所有框架）。
    var mainFrameOnly: Bool? = nil
}

struct InstalledPlugin: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var kind: PluginKind
    var enabled: Bool
    var version: String?
    var detail: String?
    var sourceFileName: String
    var installedAt: Date
    var matches: [String]
    var excludes: [String]
    var runAt: PluginRunAt
    var assets: [PluginAsset]
    var unsupportedNotes: [String]
    var contentRuleIdentifier: String?
    var supportsInjection: Bool {
        switch kind {
        case .userScript, .userStyle, .chromeExtension:
            return assets.contains { $0.kind == "js" || $0.kind == "css" }
        case .contentRuleList:
            return contentRuleIdentifier != nil
        }
    }
}

@MainActor
final class PluginStore: ObservableObject {
    @Published private(set) var plugins: [InstalledPlugin] = []
    @Published private(set) var revision = 0
    @Published var lastError: String?
    private let root: URL
    private let metaURL: URL
    private let ruleStore = WKContentRuleListStore.default()
    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        root = docs.appendingPathComponent("LanPlugins", isDirectory: true)
        metaURL = root.appendingPathComponent("plugins.json")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        load()
        Task { await recompileContentRules() }
    }
    var enabledCount: Int { plugins.filter(\.enabled).count }
    func pluginDirectory(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func setEnabled(id: UUID, enabled: Bool) {
        guard let idx = plugins.firstIndex(where: { $0.id == id }) else { return }
        plugins[idx].enabled = enabled
        persist(); bump()
        Task { await recompileContentRules() }
    }
    func remove(id: UUID) {
        try? FileManager.default.removeItem(at: pluginDirectory(for: id))
        plugins.removeAll { $0.id == id }
        persist(); bump()
        Task { await recompileContentRules() }
    }
    func importFile(from url: URL) async {
        lastError = nil
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let name = url.lastPathComponent
            let ext = url.pathExtension.lowercased()
            if ext == "css" {
                try importUserStyle(data: data, fileName: name)
            } else if ext == "js" || name.lowercased().hasSuffix(".user.js") {
                try importUserScript(data: data, fileName: name)
            } else if ext == "json" {
                try await importContentRules(data: data, fileName: name)
            } else if ext == "zip" || ext == "crx" {
                try await importExtensionPackage(data: data, fileName: name)
            } else if lookLikeAdblockList(data) {
                try await importAdblockList(data: data, fileName: name)
            } else {
                throw PluginError.message("不支持的文件类型。可导入 .user.js / .js / .css / .json / .zip / .crx。")
            }
            bump()
            await recompileContentRules()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func applyToUserContentController(_ controller: WKUserContentController) async {
        controller.removeAllUserScripts()
        controller.removeAllContentRuleLists()
        for plugin in plugins where plugin.enabled {
            let dir = pluginDirectory(for: plugin.id)
            for asset in plugin.assets {
                // 已经保存的旧数据也再检查一次路径，避免读到插件目录以外。
                guard let file = Self.containedFile(dir: dir, relative: asset.relativePath) else { continue }
                guard let data = try? Data(contentsOf: file),
                      let text = String(data: data, encoding: .utf8) else { continue }
                // 每组 content_scripts 按自己的 matches / exclude_matches / run_at 判断。
                let matches = asset.matches ?? plugin.matches
                let excludes = asset.excludes ?? plugin.excludes
                let runAt = asset.runAt ?? plugin.runAt
                let mainOnly = asset.mainFrameOnly ?? false
                if asset.kind == "js" {
                    let wrapped = Self.wrapJS(text, matches: matches, excludes: excludes)
                    controller.addUserScript(WKUserScript(source: wrapped, injectionTime: runAt.wkInjection, forMainFrameOnly: mainOnly))
                } else if asset.kind == "css" {
                    let wrapped = Self.wrapCSS(text, matches: matches, excludes: excludes)
                    controller.addUserScript(WKUserScript(source: wrapped, injectionTime: .atDocumentStart, forMainFrameOnly: mainOnly))
                }
            }
            if plugin.kind == .contentRuleList,
               let ident = plugin.contentRuleIdentifier,
               let list = await compileRuleList(identifier: ident, pluginID: plugin.id) {
                controller.add(list)
            }
        }
    }

    private func importUserScript(data: Data, fileName: String) throws {
        guard let source = String(data: data, encoding: .utf8) else {
            throw PluginError.message("脚本不是 UTF-8 文本。")
        }
        let meta = UserScriptParser.parse(source)
        let id = UUID()
        let dir = pluginDirectory(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let rel = "script.user.js"
        try data.write(to: dir.appendingPathComponent(rel))
        var notes: [String] = []
        if meta.grants.contains(where: { $0.lowercased() != "none" }) {
            notes.append("不支持 GM_/Tampermonkey 等扩展 API（@grant 会被忽略）。")
        }
        if !meta.requireURLs.isEmpty {
            notes.append("不支持 @require 远程依赖。")
        }
        let plugin = InstalledPlugin(
            id: id,
            name: meta.name.isEmpty ? fileName : meta.name,
            kind: .userScript,
            enabled: true,
            version: meta.version,
            detail: meta.desc.isEmpty ? "用户脚本 · 按 @match/@include 注入" : meta.desc,
            sourceFileName: fileName,
            installedAt: Date(),
            matches: meta.matches.isEmpty && meta.includes.isEmpty ? ["*://*/*"] : (meta.matches + meta.includes),
            excludes: meta.excludes,
            runAt: meta.runAt,
            assets: [PluginAsset(relativePath: rel, kind: "js")],
            unsupportedNotes: notes,
            contentRuleIdentifier: nil
        )
        plugins.append(plugin)
        persist()
    }

    private func importUserStyle(data: Data, fileName: String) throws {
        guard String(data: data, encoding: .utf8) != nil else {
            throw PluginError.message("样式不是 UTF-8 文本。")
        }
        let id = UUID()
        let dir = pluginDirectory(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let rel = "style.css"
        try data.write(to: dir.appendingPathComponent(rel))
        let plugin = InstalledPlugin(
            id: id,
            name: fileName,
            kind: .userStyle,
            enabled: true,
            version: nil,
            detail: "用户 CSS，将注入到页面",
            sourceFileName: fileName,
            installedAt: Date(),
            matches: ["*://*/*"],
            excludes: [],
            runAt: .documentStart,
            assets: [PluginAsset(relativePath: rel, kind: "css")],
            unsupportedNotes: ["没有站点匹配元数据时会对所有网页生效。"],
            contentRuleIdentifier: nil
        )
        plugins.append(plugin)
        persist()
    }
    private func importContentRules(data: Data, fileName: String) async throws {
        guard let obj = try? JSONSerialization.jsonObject(with: data), obj is [Any] else {
            if lookLikeAdblockList(data) {
                try await importAdblockList(data: data, fileName: fileName)
                return
            }
            throw PluginError.message("拦截规则需要 Safari 内容拦截 JSON 数组，或可转换的简易广告规则列表。")
        }
        let id = UUID()
        let dir = pluginDirectory(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let rel = "rules.json"
        try data.write(to: dir.appendingPathComponent(rel))
        let ident = "lan.rules.\(id.uuidString)"
        let plugin = InstalledPlugin(
            id: id,
            name: fileName,
            kind: .contentRuleList,
            enabled: true,
            version: nil,
            detail: "WKContentRuleList 内容拦截",
            sourceFileName: fileName,
            installedAt: Date(),
            matches: [],
            excludes: [],
            runAt: .documentStart,
            assets: [PluginAsset(relativePath: rel, kind: "rules")],
            unsupportedNotes: ["只支持 Safari 内容拦截规则子集，不是完整 uBlock 引擎。"],
            contentRuleIdentifier: ident
        )
        plugins.append(plugin)
        persist()
        _ = await compileRuleList(identifier: ident, pluginID: id)
    }

    private func importAdblockList(data: Data, fileName: String) async throws {
        guard let text = String(data: data, encoding: .utf8) else {
            throw PluginError.message("规则列表不是文本。")
        }
        let json = AdblockToContentRules.convert(text)
        guard let jsonData = json.data(using: .utf8) else {
            throw PluginError.message("规则转换失败。")
        }
        let id = UUID()
        let dir = pluginDirectory(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try jsonData.write(to: dir.appendingPathComponent("rules.json"))
        let ident = "lan.rules.\(id.uuidString)"
        let plugin = InstalledPlugin(
            id: id,
            name: fileName,
            kind: .contentRuleList,
            enabled: true,
            version: nil,
            detail: "由简易广告规则转换的 WKContentRuleList",
            sourceFileName: fileName,
            installedAt: Date(),
            matches: [],
            excludes: [],
            runAt: .documentStart,
            assets: [PluginAsset(relativePath: "rules.json", kind: "rules")],
            unsupportedNotes: ["只转换常见的 ||domain^ 网络拦截与部分 ##css 隐藏；完整 uBlock 语法不支持。"],
            contentRuleIdentifier: ident
        )
        plugins.append(plugin)
        persist()
        _ = await compileRuleList(identifier: ident, pluginID: id)
    }

    private func importExtensionPackage(data: Data, fileName: String) async throws {
        let zipData = try CRXStripper.zipPayload(from: data)
        let id = UUID()
        let dir = pluginDirectory(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try MinimalZip.unzip(zipData, to: dir)
        let manifestURL = findManifest(in: dir)
        guard let manifestURL,
              let manifestData = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any] else {
            throw PluginError.message("扩展包里没有可读的 manifest.json。")
        }
        let name = ((manifest["name"] as? String) ?? fileName).replacingOccurrences(of: "__MSG_", with: "")
        let version = manifest["version"] as? String
        let contentScripts = manifest["content_scripts"] as? [[String: Any]] ?? []
        var assets: [PluginAsset] = []
        var matches: [String] = []
        var excludes: [String] = []
        var runAt: PluginRunAt = .documentEnd
        var notes: [String] = [
            "不支持 background / service_worker。",
            "不支持 chrome.* / browser.* 扩展 API。",
            "不支持扩展弹窗、选项页、侧边栏。",
            "只注入 manifest 里的 content_scripts（JS/CSS）。",
        ]
        if contentScripts.isEmpty {
            notes.insert("这个扩展没有 content_scripts，安装后不会对网页注入任何脚本。", at: 0)
        }
        let base = manifestURL.deletingLastPathComponent()
        var rejectedPaths = 0
        for (idx, entry) in contentScripts.enumerated() {
            let entryMatches = (entry["matches"] as? [String]) ?? []
            let entryExclude = (entry["exclude_matches"] as? [String]) ?? []
            matches.append(contentsOf: entryMatches)
            excludes.append(contentsOf: entryExclude)
            var entryRunAt: PluginRunAt = .documentIdle
            if let raw = entry["run_at"] as? String {
                if raw.contains("start") { entryRunAt = .documentStart }
                else if raw.contains("end") { entryRunAt = .documentEnd }
                else { entryRunAt = .documentIdle }
            }
            runAt = entryRunAt
            let allFrames = (entry["all_frames"] as? Bool) ?? false
            // 没有 matches 的一组按 Chrome 规则不注入任何网站，不要当成匹配全部。
            let groupMatches = entryMatches.isEmpty ? ["lan-nomatch:"] : entryMatches
            for jsName in (entry["js"] as? [String]) ?? [] {
                guard let src = resolveExtensionFile(base: base, relative: jsName, pluginRoot: dir) else {
                    rejectedPaths += 1
                    continue
                }
                guard let fileData = try? Data(contentsOf: src) else { continue }
                let rel = "content_\(idx)_\(assets.count).js"
                try fileData.write(to: dir.appendingPathComponent(rel))
                assets.append(PluginAsset(
                    relativePath: rel, kind: "js",
                    matches: groupMatches, excludes: entryExclude,
                    runAt: entryRunAt, mainFrameOnly: !allFrames
                ))
            }
            for cssName in (entry["css"] as? [String]) ?? [] {
                guard let src = resolveExtensionFile(base: base, relative: cssName, pluginRoot: dir) else {
                    rejectedPaths += 1
                    continue
                }
                guard let fileData = try? Data(contentsOf: src) else { continue }
                let rel = "content_\(idx)_\(assets.count).css"
                try fileData.write(to: dir.appendingPathComponent(rel))
                assets.append(PluginAsset(
                    relativePath: rel, kind: "css",
                    matches: groupMatches, excludes: entryExclude,
                    runAt: .documentStart, mainFrameOnly: !allFrames
                ))
            }
        }
        if rejectedPaths > 0 {
            notes.append("有 \(rejectedPaths) 个脚本或样式路径不存在、或指向插件目录以外，已跳过。")
        }
        let plugin = InstalledPlugin(
            id: id,
            name: name.isEmpty ? fileName : name,
            kind: .chromeExtension,
            enabled: !assets.isEmpty,
            version: version,
            detail: assets.isEmpty ? "扩展包已导入，但没有可注入的 content_scripts" : "已提取 content_scripts，可注入网页",
            sourceFileName: fileName,
            installedAt: Date(),
            matches: matches.isEmpty ? ["*://*/*"] : Array(Set(matches)),
            excludes: Array(Set(excludes)),
            runAt: runAt,
            assets: assets,
            unsupportedNotes: notes,
            contentRuleIdentifier: nil
        )
        plugins.append(plugin)
        persist()
    }
    private func findManifest(in dir: URL) -> URL? {
        let direct = dir.appendingPathComponent("manifest.json")
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        if let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) {
            for case let file as URL in enumerator where file.lastPathComponent == "manifest.json" { return file }
        }
        return nil
    }
    /// 解析 manifest 里的相对路径，标准化后必须仍在插件目录内，并且文件存在。
    private func resolveExtensionFile(base: URL, relative: String, pluginRoot: URL) -> URL? {
        var rel = relative.trimmingCharacters(in: .whitespacesAndNewlines)
        if let decoded = rel.removingPercentEncoding { rel = decoded }
        guard !rel.isEmpty, !rel.contains("\0") else { return nil }
        rel = rel.replacingOccurrences(of: "\\", with: "/")
        // 绝对路径和带协议的路径不接受。
        guard !rel.hasPrefix("/"), !rel.contains("://") else { return nil }
        let candidate = base.appendingPathComponent(rel).standardizedFileURL.resolvingSymlinksInPath()
        let root = pluginRoot.standardizedFileURL.resolvingSymlinksInPath()
        guard candidate.path.hasPrefix(root.path + "/") else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        return candidate
    }

    static func containedFile(dir: URL, relative: String) -> URL? {
        guard !relative.isEmpty, !relative.hasPrefix("/") else { return nil }
        let candidate = dir.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
        let root = dir.standardizedFileURL.resolvingSymlinksInPath()
        guard candidate.path.hasPrefix(root.path + "/") else { return nil }
        return candidate
    }
    private func lookLikeAdblockList(_ data: Data) -> Bool {
        guard let text = String(data: data.prefix(4000), encoding: .utf8) else { return false }
        return text.contains("||") || text.contains("##") || text.lowercased().contains("[adblock")
    }
    private func compileRuleList(identifier: String, pluginID: UUID) async -> WKContentRuleList? {
        let file = pluginDirectory(for: pluginID).appendingPathComponent("rules.json")
        guard let data = try? Data(contentsOf: file), let json = String(data: data, encoding: .utf8) else { return nil }
        return await withCheckedContinuation { continuation in
            ruleStore?.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, error in
                if let error {
                    Task { @MainActor in self.lastError = "内容拦截规则编译失败：\(error.localizedDescription)" }
                    continuation.resume(returning: nil)
                } else { continuation.resume(returning: list) }
            }
        }
    }
    private func recompileContentRules() async {
        for plugin in plugins where plugin.kind == .contentRuleList {
            if let ident = plugin.contentRuleIdentifier { _ = await compileRuleList(identifier: ident, pluginID: plugin.id) }
        }
    }
    private func load() {
        guard let data = try? Data(contentsOf: metaURL),
              let decoded = try? JSONDecoder().decode([InstalledPlugin].self, from: data) else { plugins = []; return }
        plugins = decoded
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(plugins) { try? data.write(to: metaURL, options: .atomic) }
    }
    private func bump() { revision += 1 }

    static func wrapJS(_ source: String, matches: [String], excludes: [String]) -> String {
        let matchJSON = (try? String(data: JSONSerialization.data(withJSONObject: matches), encoding: .utf8)) ?? "[]"
        let excludeJSON = (try? String(data: JSONSerialization.data(withJSONObject: excludes), encoding: .utf8)) ?? "[]"
        var out = "(function(){\n"
        out += "  const matches = " + matchJSON + ";\n"
        out += "  const excludes = " + excludeJSON + ";\n"
        out += "  function hostGlob(pat, url){\n"
        out += "    try {\n"
        out += "      if (pat === '<all_urls>' || pat === '*://*/*') return true;\n"
        out += "      const u = new URL(url);\n"
        out += "      const m = /^(\\*|https?|file|ftp):\\/\\/(\\*|(?:\\*\\.)?[^\\/]*)(\\/.*)?$/.exec(pat);\n"
        out += "      if (!m) return false;\n"
        out += "      const scheme = m[1];\n"
        out += "      if (scheme !== '*' && scheme !== u.protocol.replace(':','')) return false;\n"
        out += "      const hostPat = m[2];\n"
        out += "      if (hostPat !== '*') {\n"
        out += "        if (hostPat.startsWith('*.')) {\n"
        out += "          const suf = hostPat.slice(2);\n"
        out += "          if (u.hostname !== suf && !u.hostname.endsWith('.'+suf)) return false;\n"
        out += "        } else if (hostPat !== u.hostname) return false;\n"
        out += "      }\n"
        out += "      var pathPat = (m[3] === undefined || m[3] === '') ? '/*' : m[3];\n"
        out += "      var rx = '';\n"
        out += "      for (var i = 0; i < pathPat.length; i++) {\n"
        out += "        var ch = pathPat.charAt(i);\n"
        out += "        if (ch === '*') { rx += '.*'; }\n"
        out += "        else if (('.+?^${}()|[]' + String.fromCharCode(92)).indexOf(ch) >= 0) { rx += String.fromCharCode(92) + ch; }\n"
        out += "        else { rx += ch; }\n"
        out += "      }\n"
        out += "      try { return new RegExp('^' + rx + '$').test(u.pathname + u.search); } catch(e) { return false; }\n"
        out += "    } catch(e) { return false; }\n"
        out += "  }\n"
        out += "  const href = location.href;\n"
        out += "  if (excludes.some(p => hostGlob(p, href))) return;\n"
        out += "  if (matches.length && !matches.some(p => hostGlob(p, href))) return;\n"
        out += "  try {\n"
        out += source
        out += "\n  } catch(e) { console.error('[澜览插件]', e); }\n"
        out += "})();\n"
        return out
    }

    static func wrapCSS(_ source: String, matches: [String], excludes: [String]) -> String {
        // 用 JSON 生成 JS 字符串字面量，避免 \r、引号、行分隔符等转义遗漏。
        let literal = (try? JSONSerialization.data(withJSONObject: [source]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        let cssLiteral = String(literal.dropFirst().dropLast())
        let cssJS = "var s=document.createElement('style');s.textContent=" + cssLiteral
            + ";(document.head||document.documentElement).appendChild(s);"
        return wrapJS(cssJS, matches: matches, excludes: excludes)
    }
}

struct PluginError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
    static func message(_ text: String) -> PluginError { PluginError(message: text) }
}
enum UserScriptParser {
    struct Meta {
        var name = ""
        var version: String?
        var desc = ""
        var matches: [String] = []
        var includes: [String] = []
        var excludes: [String] = []
        var runAt: PluginRunAt = .documentEnd
        var grants: [String] = []
        var requireURLs: [String] = []
    }
    static func parse(_ source: String) -> Meta {
        var meta = Meta()
        guard let start = source.range(of: "==UserScript=="),
              let end = source.range(of: "==/UserScript==") else {
            meta.matches = ["*://*/*"]
            return meta
        }
        let block = source[start.upperBound..<end.lowerBound]
        for line in block.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("//") else { continue }
            var body = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard body.hasPrefix("@") else { continue }
            body = String(body.dropFirst())
            let parts = body.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard let key = parts.first.map(String.init) else { continue }
            let value = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
            switch key {
            case "name": meta.name = value
            case "version": meta.version = value
            case "description": meta.desc = value
            case "match": meta.matches.append(value)
            case "include": meta.includes.append(value)
            case "exclude", "exclude_match": meta.excludes.append(value)
            case "run-at":
                if value.contains("start") { meta.runAt = .documentStart }
                else if value.contains("idle") { meta.runAt = .documentIdle }
                else { meta.runAt = .documentEnd }
            case "grant": meta.grants.append(value)
            case "require": meta.requireURLs.append(value)
            default: break
            }
        }
        return meta
    }
}

enum AdblockToContentRules {
    static func convert(_ text: String) -> String {
        var rules: [[String: Any]] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("!") || line.hasPrefix("[") { continue }
            if line.hasPrefix("@@") { continue }
            if line.contains("##") {
                let parts = line.components(separatedBy: "##")
                guard parts.count == 2 else { continue }
                let domain = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                let selector = parts[1]
                guard !selector.isEmpty else { continue }
                var trigger: [String: Any] = ["url-filter": ".*"]
                if !domain.isEmpty { trigger["if-domain"] = [domain] }
                rules.append(["trigger": trigger, "action": ["type": "css-display-none", "selector": selector]])
                if rules.count >= 25000 { break }
                continue
            }
            if line.hasPrefix("||") {
                var domain = String(line.dropFirst(2))
                if let idx = domain.firstIndex(where: { $0 == "^" || $0 == "/" || $0 == "*" || $0 == "$" }) {
                    domain = String(domain[..<idx])
                }
                domain = domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                guard !domain.isEmpty, domain.contains(".") else { continue }
                let filter = domain.replacingOccurrences(of: ".", with: "\\.")
                rules.append(["trigger": ["url-filter": filter], "action": ["type": "block"]])
            }
            if rules.count >= 25000 { break }
        }
        if rules.isEmpty {
            rules.append(["trigger": ["url-filter": "^https?://example\\.invalid/"], "action": ["type": "block"]])
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }
}

enum CRXStripper {
    static func zipPayload(from data: Data) throws -> Data {
        let magic = Data("Cr24".utf8)
        if data.count >= 16, data.prefix(4) == magic {
            let version = data.subdata(in: 4..<8).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
            if version == 2 {
                let pubLen = Int(data.subdata(in: 8..<12).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian })
                let sigLen = Int(data.subdata(in: 12..<16).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian })
                let offset = 16 + pubLen + sigLen
                guard data.count > offset else { throw PluginError.message("CRX2 数据不完整。") }
                return data.suffix(from: offset)
            } else if version == 3 {
                let headerLen = Int(data.subdata(in: 8..<12).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian })
                let offset = 12 + headerLen
                guard data.count > offset else { throw PluginError.message("CRX3 数据不完整。") }
                return data.suffix(from: offset)
            } else {
                throw PluginError.message("不支持的 CRX 版本。")
            }
        }
        if data.count >= 4, data[0] == 0x50, data[1] == 0x4b { return data }
        throw PluginError.message("不是有效的 zip/crx 扩展包。")
    }
}

enum MinimalZip {
    private static let maxEntryCount = 5_000
    private static let maxSingleFileSize = 32 * 1024 * 1024
    private static let maxTotalSize = 100 * 1024 * 1024

    static func unzip(_ data: Data, to directory: URL) throws {
        var offset = 0
        let bytes = [UInt8](data)
        var entryCount = 0
        var totalWritten = 0
        let root = directory.standardizedFileURL

        while offset + 30 <= bytes.count {
            guard bytes[offset] == 0x50, bytes[offset + 1] == 0x4b,
                  bytes[offset + 2] == 0x03, bytes[offset + 3] == 0x04 else { break }

            entryCount += 1
            guard entryCount <= maxEntryCount else {
                throw PluginError.message("扩展包含太多文件。")
            }

            let method = UInt16(bytes[offset + 8]) | (UInt16(bytes[offset + 9]) << 8)
            let compSize = Int(Self.u32(bytes, offset + 18))
            let uncompSize = Int(Self.u32(bytes, offset + 22))
            let nameLen = Int(UInt16(bytes[offset + 26]) | (UInt16(bytes[offset + 27]) << 8))
            let extraLen = Int(UInt16(bytes[offset + 28]) | (UInt16(bytes[offset + 29]) << 8))
            let nameStart = offset + 30
            let nameEnd = nameStart + nameLen
            guard nameLen > 0, nameLen <= 512,
                  nameEnd + extraLen + compSize <= bytes.count else { break }

            let name = String(bytes: bytes[nameStart..<nameEnd], encoding: .utf8) ?? "entry"
            let dataStart = nameEnd + extraLen
            let payload = Data(bytes[dataStart..<(dataStart + compSize)])
            offset = dataStart + compSize

            // 防止 Zip Slip：解压目标必须仍在插件目录内。
            let dest = directory.appendingPathComponent(name).standardizedFileURL
            guard dest.path == root.path || dest.path.hasPrefix(root.path + "/") else {
                throw PluginError.message("扩展包含非法的文件路径。")
            }

            if name.hasSuffix("/") {
                try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
                continue
            }

            guard uncompSize <= maxSingleFileSize else {
                throw PluginError.message("扩展包里有文件过大。")
            }

            let out: Data
            if method == 0 {
                out = payload
            } else if method == 8 {
                out = try inflateRaw(payload, expected: uncompSize)
            } else {
                throw PluginError.message("扩展包含不支持的压缩方式。")
            }

            guard out.count <= maxSingleFileSize else {
                throw PluginError.message("扩展包里有文件过大。")
            }
            totalWritten += out.count
            guard totalWritten <= maxTotalSize else {
                throw PluginError.message("扩展包解压后过大。")
            }

            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try out.write(to: dest)
        }
    }

    private static func u32(_ bytes: [UInt8], _ i: Int) -> UInt32 {
        UInt32(bytes[i]) | (UInt32(bytes[i + 1]) << 8) | (UInt32(bytes[i + 2]) << 16) | (UInt32(bytes[i + 3]) << 24)
    }

    private static func inflateRaw(_ data: Data, expected: Int) throws -> Data {
        if data.isEmpty { return Data() }
        var stream = z_stream()
        var status = inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw PluginError.message("解压初始化失败。") }
        defer { inflateEnd(&stream) }

        // 只按声明大小分配，并强制上限，避免压缩炸弹耗尽内存。
        let capacity = min(max(expected, 1), maxSingleFileSize)
        var out = [UInt8](repeating: 0, count: capacity)
        status = data.withUnsafeBytes { src -> Int32 in
            guard let base = src.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer(mutating: base)
            stream.avail_in = uInt(data.count)
            return out.withUnsafeMutableBufferPointer { dst -> Int32 in
                stream.next_out = dst.baseAddress
                stream.avail_out = uInt(dst.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END else {
            throw PluginError.message("扩展包解压失败或超出大小限制。")
        }
        return Data(out.prefix(Int(stream.total_out)))
    }
}
