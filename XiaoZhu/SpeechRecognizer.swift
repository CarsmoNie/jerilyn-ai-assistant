import AVFoundation
import Foundation
import Speech

/// 语音输入：Speech 框架 + 麦克风，优先走设备端识别
@MainActor
final class SpeechRecognizer: ObservableObject {
    @Published var isRecording = false
    @Published var transcript = ""
    @Published var errorText: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var audioEngine: AVAudioEngine?
    private var bufferRequest: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var isTearingDown = false

    func start() async {
        guard !isRecording else { return }
        errorText = nil
        transcript = ""

        guard await ensurePermissions() else { return }
        guard let recognizer, recognizer.isAvailable else {
            errorText = "语音识别现在不可用，检查下网络，或者直接打字也行。"
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let engine = AVAudioEngine()
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition {
                request.requiresOnDeviceRecognition = true
            }

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }

            engine.prepare()
            try engine.start()

            audioEngine = engine
            bufferRequest = request
            isRecording = true

            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                        if result.isFinal {
                            self.finish()
                        }
                    }
                    if error != nil {
                        self.finish()
                    }
                }
            }
        } catch {
            errorText = "麦克风启动失败：\(error.localizedDescription)"
            finish()
        }
    }

    func stop() {
        bufferRequest?.endAudio()
        finish()
    }

    // MARK: 收尾

    private func finish() {
        guard !isTearingDown else { return }
        isTearingDown = true

        if let engine = audioEngine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
        bufferRequest?.endAudio()
        bufferRequest = nil
        task?.cancel()
        task = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        isTearingDown = false
    }

    // MARK: 权限

    private func ensurePermissions() async -> Bool {
        let speechStatus: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else {
            errorText = "没给语音识别权限。到「设置 > 小助 > 语音识别」里打开。"
            return false
        }

        let micGranted: Bool = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        guard micGranted else {
            errorText = "没给麦克风权限。到「设置 > 小助 > 麦克风」里打开。"
            return false
        }
        return true
    }
}
