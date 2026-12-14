import Foundation

/// 只读终端的命令白名单。1.8.x 只允许查看，不允许写、删、改配置。
enum ServerReadOnlyGuard {
    private static let allowed: Set<String> = [
        "ls", "cat", "head", "tail", "grep", "find", "df", "du", "free",
        "uptime", "uname", "whoami", "pwd", "date", "hostname", "nproc",
        "ps", "ss", "ip", "lsblk", "lscpu", "journalctl", "systemctl", "docker"
    ]

    static func validate(_ raw: String) -> String? {
        let command = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return "命令是空的。" }
        guard command.count <= 500 else { return "命令太长。" }

        let forbidden = [";", "|", "&", ">", "<", "`", "$(", "\n", "\r"]
        if forbidden.contains(where: { command.contains($0) }) {
            return "只读模式不支持管道、重定向和命令拼接。"
        }

        let parts = command.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard let head = parts.first else { return "命令是空的。" }
        guard allowed.contains(head) else {
            return "只读模式不允许 \(head)。可以先使用 ls / cat / tail / df / free 等只读命令。"
        }

        if head == "systemctl" {
            let sub = parts.dropFirst().first ?? ""
            let permitted: Set<String> = ["status", "list-units", "list-unit-files", "show", "is-active", "is-enabled"]
            guard permitted.contains(sub) else {
                return "只读模式只允许 systemctl status / list / show / is-active。"
            }
        }

        if head == "docker" {
            let sub = parts.dropFirst().first ?? ""
            let permitted: Set<String> = ["ps", "logs", "images", "inspect", "version", "info"]
            guard permitted.contains(sub) else {
                return "只读模式只允许 docker ps / logs / images / inspect / version / info。"
            }
        }

        return nil
    }

    static func quote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
