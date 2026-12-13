import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

enum LocalModelAvailability: Equatable {
    case available
    case unavailable(String)
    case requiresIOS26

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    var detail: String {
        switch self {
        case .available:
            return "可用 · 文本在本机生成，不上传"
        case .unavailable(let reason):
            return reason
        case .requiresIOS26:
            return "需要 iOS 26 与 Apple Intelligence"
        }
    }
}

enum LocalModelError: LocalizedError {
    case unavailable
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: return "本地系统模型不可用。"
        case .cancelled: return "本地生成已停止。"
        case .failed(let message): return message
        }
    }
}

/// Apple Foundation Models（iOS 26+）的薄封装。
/// 不可用时只返回状态，不影响远程接口。
@MainActor
enum LocalModelService {
    static var availability: LocalModelAvailability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible:
                    return .unavailable("这台设备不支持 Apple Intelligence")
                case .appleIntelligenceNotEnabled:
                    return .unavailable("请在系统设置里打开 Apple Intelligence")
                case .modelNotReady:
                    return .unavailable("本地模型正在准备，稍后再试")
                @unknown default:
                    return .unavailable("本地系统模型不可用")
                }
            @unknown default:
                return .unavailable("本地系统模型不可用")
            }
        }
        #endif
        return .requiresIOS26
    }

    static func stream(
        instructions: String,
        prompt: String,
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(instructions: instructions)
            do {
                for try await snapshot in session.streamResponse(to: prompt) {
                    if Task.isCancelled { throw LocalModelError.cancelled }
                    onDelta(snapshot.content)
                }
            } catch is CancellationError {
                throw LocalModelError.cancelled
            } catch {
                throw LocalModelError.failed(error.localizedDescription)
            }
            return
        }
        #endif
        throw LocalModelError.unavailable
    }
}
