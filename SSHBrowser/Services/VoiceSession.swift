import AVFoundation
import Foundation
import Speech

/// 语音对话状态机：本机识别 + 本机朗读。
/// 只把识别出来的文字交给上层发送，音频不离开设备。
@MainActor
final class VoiceSessionController: NSObject, ObservableObject {
    enum Phase: Equatable {
        case idle
        case listening
        case thinking
        case speaking
        case failed(String)

        var title: String {
            switch self {
            case .idle: return "点击开始"
            case .listening: return "正在听…"
            case .thinking: return "正在想…"
            case .speaking: return "正在说…"
            case .failed: return "语音不可用"
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var liveTranscript = ""
    @Published private(set) var level: CGFloat = 0
    @Published var isMuted = false {
        didSet {
            guard phase != .thinking, phase != .speaking else { return }
            if isMuted {
                stopListening()
            } else if wantsListening {
                startListening()
            }
        }
    }

    var onFinalUtterance: ((String) -> Void)?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceTimer: Timer?
    private var heardSpeech = false
    private var wantsListening = false
    private var tapInstalled = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: - 生命周期

    func start() async {
        guard await requestPermissions() else {
            phase = .failed("需要麦克风和语音识别权限。到系统设置 → 澜览里打开后再试。")
            return
        }
        wantsListening = true
        configureSession()
        startListening()
    }

    func stop() {
        wantsListening = false
        stopListening()
        synthesizer.stopSpeaking(at: .immediate)
        deactivateSession()
        phase = .idle
        liveTranscript = ""
    }

    func interrupt() {
        switch phase {
        case .speaking:
            synthesizer.stopSpeaking(at: .immediate)
            wantsListening = true
            startListening()
        case .listening:
            finishUtterance()
        default:
            break
        }
    }

    func speak(_ text: String) {
        stopListening()
        let clean = VoiceText.sanitize(text)
        guard !clean.isEmpty else {
            resumeListening()
            return
        }
        phase = .speaking
        let utterance = AVSpeechUtterance(string: clean)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = 0.48
        utterance.pitchMultiplier = 1.0
        utterance.postUtteranceDelay = 0.1
        synthesizer.speak(utterance)
    }

    // MARK: - 权限 / 音频会话

    private func requestPermissions() async -> Bool {
        let speechGranted: Bool = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
        guard speechGranted else { return false }

        return await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(
            .playAndRecord,
            mode: .voiceChat,
            options: [.defaultToSpeaker, .allowBluetooth]
        )
        try? session.setActive(true)
    }

    private func deactivateSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - 识别

    private func startListening() {
        guard wantsListening, !isMuted, !audioEngine.isRunning else { return }
        guard let recognizer, recognizer.isAvailable else {
            phase = .failed("语音识别暂时不可用，请检查网络或稍后再试。")
            return
        }

        liveTranscript = ""
        heardSpeech = false
        phase = .listening

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.request = request

        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            phase = .failed("没有找到可用的麦克风。")
            return
        }

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            self?.updateLevel(buffer)
        }
        tapInstalled = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            phase = .failed("麦克风启动失败：\(error.localizedDescription)")
            return
        }

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                self?.handle(result: result, error: error)
            }
        }

        scheduleSilenceTimer()
    }

    private func stopListening() {
        silenceTimer?.invalidate()
        silenceTimer = nil

        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
        level = 0
    }

    private func handle(result: SFSpeechRecognitionResult?, error: Error?) {
        if let result {
            let text = result.bestTranscription.formattedString
            liveTranscript = text
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                heardSpeech = true
                scheduleSilenceTimer()
            }
            if result.isFinal {
                finishUtterance()
                return
            }
        }
        if error != nil, heardSpeech {
            finishUtterance()
        }
    }

    private func finishUtterance() {
        guard phase == .listening else { return }
        let text = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        stopListening()
        liveTranscript = ""
        guard !text.isEmpty else {
            resumeListening()
            return
        }
        phase = .thinking
        onFinalUtterance?(text)
    }

    private func resumeListening() {
        guard wantsListening, !isMuted else {
            phase = .idle
            return
        }
        startListening()
    }

    private func scheduleSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 1.25, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.phase == .listening else { return }
                if self.heardSpeech {
                    self.finishUtterance()
                }
            }
        }
    }

    nonisolated private func updateLevel(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return }
        var sum: Float = 0
        for index in 0..<count {
            let sample = channel[index]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(count))
        let value = max(0, min(1, CGFloat(rms) * 9))
        Task { @MainActor [weak self] in
            self?.level = value
        }
    }
}

extension VoiceSessionController: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.resumeListening()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.phase == .speaking else { return }
            self.resumeListening()
        }
    }
}

enum VoiceText {
    /// 朗读前去掉 Markdown / 链接 / 代码块，避免念出一堆符号。
    static func sanitize(_ raw: String) -> String {
        var text = raw
        text = text.replacingOccurrences(
            of: "```[\\s\\S]*?```",
            with: "（代码已显示在屏幕上）",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "`([^`]*)`",
            with: "$1",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "\\[([^\\]]+)\\]\\([^\\)]+\\)",
            with: "$1",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "https?://\\S+",
            with: "链接",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "[#>*_~|-]{1,}",
            with: " ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = 1200
        guard trimmed.count > limit else { return trimmed }
        let index = trimmed.index(trimmed.startIndex, offsetBy: limit)
        return String(trimmed[..<index]) + "。更多内容在屏幕上。"
    }
}
