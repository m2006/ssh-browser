import Foundation

struct ServerSnapshot: Equatable {
    var host: String
    var osName: String
    var kernel: String
    var uptime: String
    var cpuCount: Int
    var load1: Double
    var load5: Double
    var load15: Double
    var memoryTotalMB: Int
    var memoryUsedMB: Int
    var memoryFreeMB: Int
    var memoryAvailableMB: Int
    var diskTotalMB: Int
    var diskUsedMB: Int
    var diskAvailableMB: Int
    var diskPercent: String

    var memoryProgress: Double {
        guard memoryTotalMB > 0 else { return 0 }
        return min(1, Double(memoryUsedMB) / Double(memoryTotalMB))
    }

    var diskProgress: Double {
        guard diskTotalMB > 0 else { return 0 }
        return min(1, Double(diskUsedMB) / Double(diskTotalMB))
    }

    var promptText: String {
        """
        服务器：\(host)
        系统：\(osName)
        内核：\(kernel)
        运行时间：\(uptime)
        CPU：\(cpuCount) 核
        负载：\(String(format: "%.2f", load1)) / \(String(format: "%.2f", load5)) / \(String(format: "%.2f", load15))
        内存：\(Self.gb(memoryUsedMB)) / \(Self.gb(memoryTotalMB))（可用 \(Self.gb(memoryAvailableMB))）
        磁盘：\(Self.gb(diskUsedMB)) / \(Self.gb(diskTotalMB))（\(diskPercent)）
        """
    }

    static func gb(_ mb: Int) -> String {
        String(format: "%.1f GB", Double(mb) / 1024.0)
    }

    static func parse(_ raw: String) -> ServerSnapshot {
        var sections: [String: String] = [:]
        var current = ""
        var buffer: [String] = []

        func flush() {
            guard !current.isEmpty else { return }
            sections[current] = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        for line in raw.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("__"), trimmed.hasSuffix("__") {
                flush()
                current = String(trimmed.dropFirst(2).dropLast(2))
                buffer = []
            } else {
                buffer.append(line)
            }
        }
        flush()

        let load = (sections["LOAD"] ?? "").split(separator: " ").compactMap { Double($0) }
        let memory = (sections["MEM"] ?? "").split(separator: " ").compactMap { Int($0) }
        let disk = (sections["DISK"] ?? "").split(separator: " ").map(String.init)

        return ServerSnapshot(
            host: sections["HOST"]?.components(separatedBy: "\n").first ?? "",
            osName: sections["OS"]?.components(separatedBy: "\n").first ?? "未知",
            kernel: sections["UNAME"]?.components(separatedBy: "\n").first ?? "",
            uptime: sections["UPTIME"]?.components(separatedBy: "\n").first ?? "",
            cpuCount: Int(sections["CPU"]?.components(separatedBy: "\n").first ?? "") ?? 1,
            load1: load.count > 0 ? load[0] : 0,
            load5: load.count > 1 ? load[1] : 0,
            load15: load.count > 2 ? load[2] : 0,
            memoryTotalMB: memory.count > 0 ? memory[0] : 0,
            memoryUsedMB: memory.count > 1 ? memory[1] : 0,
            memoryFreeMB: memory.count > 2 ? memory[2] : 0,
            memoryAvailableMB: memory.count > 3 ? memory[3] : 0,
            diskTotalMB: disk.count > 0 ? Int(disk[0]) ?? 0 : 0,
            diskUsedMB: disk.count > 1 ? Int(disk[1]) ?? 0 : 0,
            diskAvailableMB: disk.count > 2 ? Int(disk[2]) ?? 0 : 0,
            diskPercent: disk.count > 3 ? disk[3] : ""
        )
    }
}
