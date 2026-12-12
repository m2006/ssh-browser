import Foundation
import PDFKit
import UIKit
import UniformTypeIdentifiers
import Vision

/// 发送给模型的一条附件。图片同时保留 data URL 和本机 OCR 文本，
/// 模型不支持图片时可以退回文字。
struct AgentAttachmentPayload {
    var name: String
    var text: String
    var imageDataURL: String?
}

/// 会话消息里展示用的轻量附件信息（不保存图片本体）。
struct AgentAttachmentSummary: Identifiable, Equatable, Codable {
    let id: UUID
    let name: String
    let icon: String

    init(id: UUID = UUID(), name: String, icon: String) {
        self.id = id
        self.name = name
        self.icon = icon
    }
}

/// 草稿附件：只在输入框里存在，发送后转换成 payload / summary。
struct AgentAttachmentDraft: Identifiable {
    let id = UUID()
    var name: String
    var icon: String
    var byteCount: Int
    var text: String
    var imageDataURL: String?
    var thumbnail: UIImage?

    var summary: AgentAttachmentSummary {
        AgentAttachmentSummary(name: name, icon: icon)
    }

    func payload(supportsImages: Bool) -> AgentAttachmentPayload {
        var body = text
        if imageDataURL != nil, body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body = "（图片，本机未识别出文字）"
        }
        return AgentAttachmentPayload(
            name: name,
            text: body,
            imageDataURL: supportsImages ? imageDataURL : nil
        )
    }
}

enum AgentAttachmentLoader {
    static let maxBytes = 25 * 1024 * 1024
    static let maxTextCharacters = 80_000

    enum LoadError: LocalizedError {
        case tooLarge
        case unreadable
        case unsupported

        var errorDescription: String? {
            switch self {
            case .tooLarge: return "文件超过 25 MB，暂时不能添加。"
            case .unreadable: return "读不出这个文件的内容。"
            case .unsupported: return "暂不支持这种文件，先试试文本、PDF、图片或代码文件。"
            }
        }
    }

    // MARK: - 图片

    static func imageDraft(data: Data, name: String) -> AgentAttachmentDraft? {
        guard let image = UIImage(data: data) else { return nil }
        return imageDraft(image: image, name: name, originalByteCount: data.count)
    }

    static func imageDraft(image: UIImage, name: String, originalByteCount: Int? = nil) -> AgentAttachmentDraft {
        let resized = downscale(image)
        let jpeg = resized.jpegData(compressionQuality: 0.8) ?? Data()
        let dataURL = jpeg.isEmpty ? nil : "data:image/jpeg;base64," + jpeg.base64EncodedString()
        let ocr = recognizeText(in: resized)
        return AgentAttachmentDraft(
            name: name,
            icon: "photo",
            byteCount: originalByteCount ?? jpeg.count,
            text: ocr,
            imageDataURL: dataURL,
            thumbnail: resized
        )
    }

    // MARK: - 文件

    static func fileDraft(url: URL) throws -> AgentAttachmentDraft {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
        let byteCount = values?.fileSize ?? 0
        guard byteCount <= maxBytes else { throw LoadError.tooLarge }

        let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension)
        let name = url.lastPathComponent.isEmpty ? "附件" : url.lastPathComponent

        if let type, type.conforms(to: .image) {
            let data = try Data(contentsOf: url)
            guard let draft = imageDraft(data: data, name: name) else { throw LoadError.unreadable }
            return draft
        }

        if let type, type.conforms(to: .pdf) {
            return try pdfDraft(url: url, name: name, byteCount: byteCount)
        }

        if let type, type.conforms(to: .text) || type.conforms(to: .json) || type.conforms(to: .xml) || type.conforms(to: .sourceCode) {
            let data = try Data(contentsOf: url)
            let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1)
                ?? ""
            guard !text.isEmpty else { throw LoadError.unreadable }
            return AgentAttachmentDraft(
                name: name,
                icon: "doc.text",
                byteCount: byteCount,
                text: limit(text),
                imageDataURL: nil,
                thumbnail: nil
            )
        }

        // 有些代码文件没有标准 UTType，按扩展名兜底。
        if let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
            return AgentAttachmentDraft(
                name: name,
                icon: "doc.text",
                byteCount: byteCount,
                text: limit(text),
                imageDataURL: nil,
                thumbnail: nil
            )
        }

        throw LoadError.unsupported
    }

    static func pdfDraft(url: URL, name: String, byteCount: Int) throws -> AgentAttachmentDraft {
        guard let document = PDFDocument(url: url) else { throw LoadError.unreadable }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !text.isEmpty {
                pages.append("第 \(index + 1) 页\n\(text)")
            }
        }
        let joined = pages.joined(separator: "\n\n")
        guard !joined.isEmpty else { throw LoadError.unreadable }
        return AgentAttachmentDraft(
            name: name,
            icon: "doc.richtext",
            byteCount: byteCount,
            text: limit(joined),
            imageDataURL: nil,
            thumbnail: nil
        )
    }

    // MARK: - 工具

    private static func limit(_ text: String) -> String {
        guard text.count > maxTextCharacters else { return text }
        let index = text.index(text.startIndex, offsetBy: maxTextCharacters)
        return String(text[..<index]) + "\n…（文件较长，已截断）"
    }

    private static func downscale(_ image: UIImage) -> UIImage {
        let maxDimension: CGFloat = 1568
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private static func recognizeText(in image: UIImage) -> String {
        guard let cgImage = image.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        let lines = (request.results ?? []).compactMap { observation in
            observation.topCandidates(1).first?.string
        }
        return lines.joined(separator: "\n")
    }
}
