import SwiftUI
import UIKit

/// 轻量 Markdown 渲染：支持代码块、标题、列表、引用、粗体 / 行内代码 / 链接。
struct AgentMarkdownView: View {
    let text: String

    var body: some View {
        let blocks = MarkdownBlock.parse(text)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                switch block.kind {
                case .code(let language, let code):
                    codeBlock(language: language, code: code)
                case .lines(let lines):
                    MarkdownLines(lines: lines)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func codeBlock(language: String, code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(language.isEmpty ? "CODE" : language.uppercased())
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制代码")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12.5, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }
}

private struct MarkdownLines: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(lines.indices, id: \.self) { index in
                lineView(lines[index])
            }
        }
    }

    @ViewBuilder
    private func lineView(_ raw: String) -> some View {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty {
            Color.clear.frame(height: 2)
        } else if line == "---" || line == "***" || line == "___" {
            Divider()
        } else if line.hasPrefix("# ") {
            inline(String(line.dropFirst(2)))
                .font(.title3.weight(.semibold))
                .padding(.top, 2)
        } else if line.hasPrefix("## ") {
            inline(String(line.dropFirst(3)))
                .font(.headline)
                .padding(.top, 2)
        } else if line.hasPrefix("### ") {
            inline(String(line.dropFirst(4)))
                .font(.subheadline.weight(.semibold))
                .padding(.top, 1)
        } else if line.hasPrefix("> ") {
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.secondary.opacity(0.35))
                    .frame(width: 2)
                inline(String(line.dropFirst(2)))
                    .foregroundStyle(.secondary)
            }
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("•").foregroundStyle(.secondary)
                inline(String(line.dropFirst(2)))
            }
            .padding(.leading, 2)
        } else if let numbered = Self.numberedPrefix(line) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(numbered.prefix)
                    .foregroundStyle(.secondary)
                inline(numbered.rest)
            }
            .padding(.leading, 2)
        } else {
            inline(line)
        }
    }

    private func inline(_ value: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: value,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(value)
    }

    private static func numberedPrefix(_ line: String) -> (prefix: String, rest: String)? {
        let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2 else { return nil }
        let head = String(parts[0])
        guard head.last == "." || head.last == ")" || head.last == "、",
              head.dropLast().allSatisfy(\.isNumber) else { return nil }
        return (head, String(parts[1]))
    }
}

private struct MarkdownBlock: Identifiable {
    enum Kind {
        case code(language: String, code: String)
        case lines([String])
    }

    let id: Int
    var kind: Kind

    static func parse(_ raw: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var current: [String] = []
        var codeLines: [String] = []
        var language = ""
        var inCode = false
        var index = 0

        func flushLines() {
            guard !current.isEmpty else { return }
            blocks.append(MarkdownBlock(id: index, kind: .lines(current)))
            index += 1
            current = []
        }

        for line in raw.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if inCode {
                    blocks.append(MarkdownBlock(id: index, kind: .code(language: language, code: codeLines.joined(separator: "\n"))))
                    index += 1
                    codeLines = []
                    language = ""
                    inCode = false
                } else {
                    flushLines()
                    inCode = true
                    language = String(line.trimmingCharacters(in: .whitespaces).dropFirst(3))
                        .trimmingCharacters(in: .whitespaces)
                }
                continue
            }
            if inCode {
                codeLines.append(line)
            } else {
                current.append(line)
            }
        }

        if inCode {
            blocks.append(MarkdownBlock(id: index, kind: .code(language: language, code: codeLines.joined(separator: "\n"))))
            index += 1
        } else {
            flushLines()
        }
        return blocks
    }
}
