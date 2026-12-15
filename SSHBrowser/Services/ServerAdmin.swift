import Foundation

/// 1.9.0 服务器管理：命令都通过用户自己的 SSH 连接执行。
enum ServerShell {
    static func quote(_ raw: String) -> String {
        "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// 拆出命令输出和退出码。没有退出码标记时按 0 处理。
    static func splitExit(_ raw: String) -> (output: String, code: Int) {
        guard let range = raw.range(of: "__LAN_EXIT:", options: .backwards) else {
            return (raw, 0)
        }
        let tail = raw[range.upperBound...]
        let codeText = tail.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = Int(codeText) ?? 0
        var output = String(raw[..<range.lowerBound])
        if output.hasSuffix("\n") { output.removeLast() }
        return (output, code)
    }

    static func display(_ raw: String) -> String {
        let (output, code) = splitExit(raw)
        let body = output.trimmingCharacters(in: .newlines)
        if code == 0 {
            return body.isEmpty ? "（没有输出）" : body
        }
        return (body.isEmpty ? "" : body + "\n") + "[退出码 \(code)]"
    }

    /// 会删除、覆盖或明显改变服务器状态的命令，执行前需要用户确认。
    static func dangerReason(_ raw: String) -> String? {
        let command = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return nil }
        let lower = command.lowercased()

        // 去掉 2>&1、2>/dev/null、>/dev/null 这类不影响文件的重定向后再判断覆盖。
        var redirectScan = lower
        for harmless in ["2>&1", "2>/dev/null", ">/dev/null", "1>/dev/null", "&>/dev/null"] {
            redirectScan = redirectScan.replacingOccurrences(of: harmless, with: "")
        }
        if redirectScan.contains(">") {
            return "命令里有重定向，可能覆盖文件"
        }

        let deleteWords: [(String, String)] = [
            ("rm", "删除文件"), ("rmdir", "删除目录"), ("unlink", "删除文件"),
            ("shred", "粉碎文件"), ("truncate", "截断文件"),
        ]
        let dangerWords: [(String, String)] = [
            ("mv", "移动或覆盖文件"), ("dd", "直接写入磁盘"), ("mkfs", "格式化磁盘"),
            ("fdisk", "修改分区"), ("parted", "修改分区"), ("wipefs", "清除文件系统签名"),
            ("reboot", "重启服务器"), ("shutdown", "关机"), ("poweroff", "关机"), ("halt", "关机"),
            ("kill", "结束进程"), ("pkill", "结束进程"), ("killall", "结束进程"),
            ("chmod", "修改权限"), ("chown", "修改所有者"), ("chattr", "修改文件属性"),
            ("passwd", "修改密码"), ("userdel", "删除用户"), ("useradd", "新增用户"), ("visudo", "修改 sudo 配置"),
            ("crontab", "修改定时任务"), ("iptables", "修改防火墙"), ("ufw", "修改防火墙"),
            ("tee", "写入文件"),
        ]

        // 按 ; | & 换行 和子 shell 拆段，看每一段的命令名。
        let separators = CharacterSet(charactersIn: ";|&\n()`{}")
        let segments = lower.components(separatedBy: separators)
        for segment in segments {
            var words = segment.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            while let first = words.first, ["sudo", "doas", "env", "nohup", "time", "command", "exec", "then", "do", "else"].contains(first) {
                words.removeFirst()
                if words.first?.contains("=") == true { words.removeFirst() }
            }
            guard var head = words.first else { continue }
            head = (head as NSString).lastPathComponent
            if let hit = deleteWords.first(where: { $0.0 == head }) { return hit.1 }
            if let hit = dangerWords.first(where: { $0.0 == head }) { return hit.1 }
            if head == "find", words.contains("-delete") || words.contains("-exec") || words.contains("-execdir") {
                return "find 会删除或执行命令"
            }
            if head == "sed", words.contains(where: { $0.hasPrefix("-i") }) { return "sed -i 会直接改文件" }
            if head == "perl", words.contains(where: { $0.hasPrefix("-i") }) { return "perl -i 会直接改文件" }
            if head == "systemctl" || head == "service" {
                let actions: Set<String> = ["start", "stop", "restart", "reload", "enable", "disable", "mask", "unmask", "kill", "daemon-reload", "reset-failed"]
                if words.contains(where: { actions.contains($0) }) { return "会改变服务状态" }
            }
            if head == "docker" || head == "podman" {
                let actions: Set<String> = ["start", "stop", "restart", "kill", "rm", "rmi", "prune", "pause", "unpause", "down", "update"]
                if words.dropFirst().contains(where: { actions.contains($0) }) { return "会改变容器状态" }
            }
            if ["apt", "apt-get", "yum", "dnf", "pacman", "apk", "pip", "pip3", "npm", "snap"].contains(head) {
                let actions: Set<String> = ["install", "remove", "purge", "upgrade", "uninstall", "autoremove", "-r", "-s", "-syu"]
                if words.dropFirst().contains(where: { actions.contains($0) }) { return "会安装、升级或卸载软件" }
            }
            if head == "git" {
                let actions: Set<String> = ["reset", "clean", "checkout", "restore", "push", "rebase"]
                if words.dropFirst().contains(where: { actions.contains($0) }) { return "可能覆盖或丢弃代码改动" }
            }
        }
        if lower.contains(":(){") { return "疑似 fork 炸弹" }
        return nil
    }
}

/// 服务器文件读写。内容用 base64 传输，避免引号和特殊字符被 shell 改写。
@MainActor
enum ServerFiles {
    static let maxEditBytes = 512 * 1024

    static func join(_ base: String, _ name: String) -> String {
        if base == "/" { return "/" + name }
        return base.hasSuffix("/") ? base + name : base + "/" + name
    }

    static func exists(_ path: String, routes: RouteCenter) async throws -> Bool {
        let raw = try await routes.runServerCommand("if [ -e \(ServerShell.quote(path)) ]; then echo LAN_YES; else echo LAN_NO; fi")
        return ServerShell.splitExit(raw).output.contains("LAN_YES")
    }

    /// 读取文本文件。返回内容和是否被截断。
    static func read(_ path: String, routes: RouteCenter) async throws -> (text: String, truncated: Bool, bytes: Int) {
        let q = ServerShell.quote(path)
        let sizeRaw = try await routes.runServerCommand("if [ -d \(q) ]; then echo LAN_DIR; elif [ -f \(q) ]; then wc -c < \(q); else echo LAN_MISSING; fi")
        let sizeText = ServerShell.splitExit(sizeRaw).output.trimmingCharacters(in: .whitespacesAndNewlines)
        if sizeText.contains("LAN_DIR") { throw SSHTunnelError.message("这是一个目录。") }
        if sizeText.contains("LAN_MISSING") { throw SSHTunnelError.message("文件不存在或无法读取。") }
        let bytes = Int(sizeText.split(separator: "\n").last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
        let raw = try await routes.runServerCommand(
            "head -c \(maxEditBytes) -- \(q) | base64 | tr -d '\\n'",
            timeout: 60,
            maxBytes: maxEditBytes * 2
        )
        let (encoded, code) = ServerShell.splitExit(raw)
        guard code == 0 else { throw SSHTunnelError.message("读取失败：\(encoded)") }
        let cleaned = encoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = Data(base64Encoded: cleaned) else {
            throw SSHTunnelError.message("文件内容无法解码，可能不是文本文件。")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw SSHTunnelError.message("这个文件不是 UTF-8 文本，暂不支持编辑。")
        }
        return (text, bytes > maxEditBytes, bytes)
    }

    /// 覆盖写入。先写临时文件再替换，失败时原文件不动。
    static func write(_ path: String, text: String, routes: RouteCenter) async throws {
        let data = Data(text.utf8)
        let b64 = data.base64EncodedString()
        let q = ServerShell.quote(path)
        let tmp = path + ".lan-tmp-\(UUID().uuidString.prefix(8))"
        let qt = ServerShell.quote(tmp)
        var command = ": > \(qt) || exit 1\n"
        let chars = Array(b64)
        var index = 0
        let chunk = 48_000
        while index < chars.count {
            let end = min(chars.count, index + chunk)
            command += "printf '%s' '\(String(chars[index..<end]))' >> \(qt) || exit 1\n"
            index = end
        }
        command += """
        if base64 -d < \(qt) > \(qt).bin 2>/dev/null || base64 -D < \(qt) > \(qt).bin 2>/dev/null; then
          if [ -e \(q) ]; then chmod --reference=\(q) \(qt).bin 2>/dev/null || true; fi
          mv -f \(qt).bin \(q) && rm -f \(qt) && echo LAN_SAVED
        else
          rm -f \(qt) \(qt).bin; echo LAN_DECODE_FAILED; exit 1
        fi
        """
        let raw = try await routes.runServerCommand(command, timeout: 120)
        let (output, code) = ServerShell.splitExit(raw)
        guard code == 0, output.contains("LAN_SAVED") else {
            _ = try? await routes.runServerCommand("rm -f \(qt) \(qt).bin")
            throw SSHTunnelError.message("保存失败：\(output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    static func delete(_ path: String, routes: RouteCenter) async throws {
        let q = ServerShell.quote(path)
        let raw = try await routes.runServerCommand("if [ -d \(q) ] && [ ! -L \(q) ]; then rmdir -- \(q); else rm -f -- \(q); fi")
        let (output, code) = ServerShell.splitExit(raw)
        guard code == 0 else {
            throw SSHTunnelError.message("删除失败：\(output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    static func makeDirectory(_ path: String, routes: RouteCenter) async throws {
        let raw = try await routes.runServerCommand("mkdir -- \(ServerShell.quote(path))")
        let (output, code) = ServerShell.splitExit(raw)
        guard code == 0 else {
            throw SSHTunnelError.message("新建失败：\(output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }
}
