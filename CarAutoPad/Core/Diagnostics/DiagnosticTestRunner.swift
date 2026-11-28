import UIKit
import AVFoundation
import CoreMedia
import Darwin

public enum DiagnosticTestMode: Equatable, Sendable {
    case homeSelfTest
    case liveProjectionTest(durationSeconds: TimeInterval)

    public var displayTitle: String {
        switch self {
        case .homeSelfTest:
            return L10n.homeSelfTestRow
        case .liveProjectionTest:
            return L10n.liveProjectionTestRow
        }
    }
}

public enum DiagnosticOverallStatus: String, Sendable {
    case pass = "PASS"
    case warn = "WARN"
    case critical = "CRITICAL"
}

public enum BottleneckCode: String, Equatable, Sendable {
    case wifiBurstJitter = "WIFI_BURST_JITTER"
    case wirelessRttJitter = "WIRELESS_RTT_JITTER"
    case localDecodeBacklog = "LOCAL_DECODE_BACKLOG"
    case touchQueueBottleneck = "TOUCH_QUEUE_BOTTLENECK"
    case thermalThrottling = "THERMAL_THROTTLING"
    case systemHealthy = "SYSTEM_HEALTHY"
}

public struct BottleneckFinding: Equatable, Sendable {
    public let code: BottleneckCode
    public let severity: DiagnosticOverallStatus
    public let title: String
    public let detail: String
    public let recommendation: String

    public init(
        code: BottleneckCode,
        severity: DiagnosticOverallStatus,
        title: String,
        detail: String,
        recommendation: String
    ) {
        self.code = code
        self.severity = severity
        self.title = title
        self.detail = detail
        self.recommendation = recommendation
    }
}

public struct LiveBenchmarkInput: Sendable {
    public let targetFps: Int
    public let rxFpsAvg: Double
    public let rxFpsMin: Int
    public let netGapMaxMs: Double
    public let rttP95Ms: Double
    public let rttMaxMs: Double
    public let rttJitterMs: Double
    public let parseMaxMs: Double
    public let layerWaitCount: Int
    public let hitchCount: Int
    public let qDropsDelta: Int
    public let notReadyDropsDelta: Int
    public let awaitingIDRDropsDelta: Int
    public let touchQueueWaitP95Ms: Double
    public let touchTotalTxP95Ms: Double
    public let startThermalState: ProcessInfo.ThermalState
    public let endThermalState: ProcessInfo.ThermalState

    public init(
        targetFps: Int,
        rxFpsAvg: Double,
        rxFpsMin: Int,
        netGapMaxMs: Double,
        rttP95Ms: Double,
        rttMaxMs: Double,
        rttJitterMs: Double,
        parseMaxMs: Double,
        layerWaitCount: Int,
        hitchCount: Int,
        qDropsDelta: Int,
        notReadyDropsDelta: Int,
        awaitingIDRDropsDelta: Int,
        touchQueueWaitP95Ms: Double,
        touchTotalTxP95Ms: Double,
        startThermalState: ProcessInfo.ThermalState,
        endThermalState: ProcessInfo.ThermalState
    ) {
        self.targetFps = targetFps
        self.rxFpsAvg = rxFpsAvg
        self.rxFpsMin = rxFpsMin
        self.netGapMaxMs = netGapMaxMs
        self.rttP95Ms = rttP95Ms
        self.rttMaxMs = rttMaxMs
        self.rttJitterMs = rttJitterMs
        self.parseMaxMs = parseMaxMs
        self.layerWaitCount = layerWaitCount
        self.hitchCount = hitchCount
        self.qDropsDelta = qDropsDelta
        self.notReadyDropsDelta = notReadyDropsDelta
        self.awaitingIDRDropsDelta = awaitingIDRDropsDelta
        self.touchQueueWaitP95Ms = touchQueueWaitP95Ms
        self.touchTotalTxP95Ms = touchTotalTxP95Ms
        self.startThermalState = startThermalState
        self.endThermalState = endThermalState
    }
}

public enum DiagnosticBottleneckAnalyzer {
    public static func analyze(_ input: LiveBenchmarkInput) -> [BottleneckFinding] {
        var findings: [BottleneckFinding] = []
        let minExpectedFps = Int(Double(max(1, input.targetFps)) * 0.75)

        if input.netGapMaxMs > 80.0 || (input.rxFpsMin > 0 && input.rxFpsMin < minExpectedFps) || input.awaitingIDRDropsDelta > 0 {
            let sev: DiagnosticOverallStatus = (input.netGapMaxMs > 160.0 || input.awaitingIDRDropsDelta > 2) ? .critical : .warn
            findings.append(BottleneckFinding(
                code: .wifiBurstJitter,
                severity: sev,
                title: "Wi-Fi Burst Jitter / Packet Gap",
                detail: String(format: "netGapMax=%.1fms, rxFpsMin=%d (target %d), awaitIDR_drops=%d", input.netGapMaxMs, input.rxFpsMin, input.targetFps, input.awaitingIDRDropsDelta),
                recommendation: "Switch phone hotspot to 5 GHz band, minimize Bluetooth/AirDrop interference, or reduce resolution/FPS."
            ))
        }

        if input.rttP95Ms > 60.0 || input.rttJitterMs > 25.0 || input.rttMaxMs > 120.0 {
            let sev: DiagnosticOverallStatus = (input.rttP95Ms > 120.0 || input.rttMaxMs > 250.0) ? .critical : .warn
            findings.append(BottleneckFinding(
                code: .wirelessRttJitter,
                severity: sev,
                title: "Wireless Control RTT Jitter",
                detail: String(format: "RTT p95=%.1fms, max=%.1fms, jitter=%.1fms", input.rttP95Ms, input.rttMaxMs, input.rttJitterMs),
                recommendation: "Keep phone closer to iPad or disable phone battery saver / background Wi-Fi scanning."
            ))
        }

        if input.parseMaxMs > 12.0 || input.layerWaitCount > 0 || input.qDropsDelta > 0 || input.notReadyDropsDelta > 0 || input.hitchCount >= 3 {
            let sev: DiagnosticOverallStatus = (input.qDropsDelta > 0 || input.notReadyDropsDelta > 0 || input.hitchCount >= 6) ? .critical : .warn
            findings.append(BottleneckFinding(
                code: .localDecodeBacklog,
                severity: sev,
                title: "Local Decode / DisplayLayer Backlog",
                detail: String(format: "parseMax=%.2fms, layerWait=%d, hitches=%d, qDrops=%d, notReady=%d", input.parseMaxMs, input.layerWaitCount, input.hitchCount, input.qDropsDelta, input.notReadyDropsDelta),
                recommendation: "Lower Frame Smoothing to Off/Low or step down resolution/codec from HEVC to H.264."
            ))
        }

        if input.touchQueueWaitP95Ms > 10.0 || input.touchTotalTxP95Ms > 25.0 {
            let sev: DiagnosticOverallStatus = input.touchTotalTxP95Ms > 50.0 ? .critical : .warn
            findings.append(BottleneckFinding(
                code: .touchQueueBottleneck,
                severity: sev,
                title: "Touch Dispatch / TX Queue Bottleneck",
                detail: String(format: "touch queueWait p95=%.2fms, totalTx p95=%.2fms", input.touchQueueWaitP95Ms, input.touchTotalTxP95Ms),
                recommendation: "Reduce background CPU load and avoid heavy UI overlays during active touch interaction."
            ))
        }

        if input.endThermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue ||
            (input.endThermalState.rawValue > input.startThermalState.rawValue && input.endThermalState.rawValue >= ProcessInfo.ThermalState.fair.rawValue) {
            let sev: DiagnosticOverallStatus = input.endThermalState == .critical ? .critical : .warn
            findings.append(BottleneckFinding(
                code: .thermalThrottling,
                severity: sev,
                title: "Device Thermal Throttling",
                detail: "Thermal state transitioned \(thermalName(input.startThermalState)) -> \(thermalName(input.endThermalState))",
                recommendation: "Improve iPad cabin airflow, avoid direct sun/charging heat, or switch to 30 FPS / 1080p."
            ))
        }

        if findings.isEmpty {
            findings.append(BottleneckFinding(
                code: .systemHealthy,
                severity: .pass,
                title: "Pipeline Healthy",
                detail: String(format: "rxFpsAvg=%.1f, netGapMax=%.1fms, RTT p95=%.1fms, hitches=%d", input.rxFpsAvg, input.netGapMaxMs, input.rttP95Ms, input.hitchCount),
                recommendation: "All wireless, decode, touch, and thermal metrics are within optimal bounds."
            ))
        }

        return findings
    }

    public static func overallStatus(for findings: [BottleneckFinding]) -> DiagnosticOverallStatus {
        if findings.contains(where: { $0.severity == .critical }) { return .critical }
        if findings.contains(where: { $0.severity == .warn }) { return .warn }
        return .pass
    }

    public static func thermalName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }
}

public struct DiagnosticTestReport: Sendable {
    public let mode: DiagnosticTestMode
    public let startedAt: Date
    public let endedAt: Date
    public let overallStatus: DiagnosticOverallStatus
    public let findings: [BottleneckFinding]
    public let summaryText: String
    public let rawLogsText: String
    public let truncatedLogCount: Int

    public var fullExportText: String {
        let truncNote = truncatedLogCount > 0 ? "\n[Note: \(truncatedLogCount) older lines truncated by ring buffer]\n" : "\n"
        return summaryText + "\n\n=== RAW LOGS ===\(truncNote)" + (rawLogsText.isEmpty ? "(No logs captured in window)" : rawLogsText)
    }
}

public final class DiagnosticTestRunner {
    public static let shared = DiagnosticTestRunner()

    private let lock = NSLock()
    public private(set) var isRunningLiveTest: Bool = false

    private var liveTimer: Timer?
    private var liveDurationSeconds: TimeInterval = 15.0
    private var liveStartDate: Date = Date()
    private var liveStartUptime: TimeInterval = 0
    private var liveStartCursor: UInt64 = 0
    private var liveStartDiag: H264VideoRendererView.RendererDiagnostics?
    private var liveStartThermal: ProcessInfo.ThermalState = .nominal
    private var savedLogCategoryStates: [DebugLogCategory: Bool] = [:]

    private weak var activeConnectionManager: ConnectionManager?
    private weak var activeVideoRenderer: H264VideoRendererView?

    private var rttSamplesMs: [Double] = []
    private var touchSamples: [TouchLatencySample] = []
    private var video1sSamples: [Video1sTelemetrySample] = []
    private var hitchSamples: [VideoHitchSample] = []
    private var audioBufferDepthSamplesMs: [Int] = []
    private var memoryMbSamples: [Double] = []

    private var progressHandler: ((Int) -> Void)?
    private var completionHandler: ((DiagnosticTestReport) -> Void)?

    private init() {}

    // MARK: - Mode A: Home Offline System Self-Test (Zero AVAudioEngine.start)

    public func runHomeSelfTest() -> DiagnosticTestReport {
        let startedAt = Date()
        let startCursor = AppLog.shared.currentLogCursor()
        AppLog.i("[SELF-TEST] Starting Home Offline System Self-Test", tag: "DiagnosticTest")

        var findings: [BottleneckFinding] = []

        // 1. Network Reachability
        let netSnap = NetworkReachabilityMonitor.shared.currentSnapshot
        if !netSnap.hasWifiInterface || netSnap.localIpv4 == nil {
            findings.append(BottleneckFinding(
                code: .wifiBurstJitter,
                severity: .warn,
                title: "Wi-Fi / Hotspot Interface Offline",
                detail: "hasWifi=\(netSnap.hasWifiInterface), localIP=\(netSnap.localIpv4 ?? "none"), gateway=\(netSnap.gatewayIpv4 ?? "none")",
                recommendation: "Connect iPad to the phone's 5 GHz personal hotspot before scanning."
            ))
        }

        // 2. OpenSSL TLS + AES-128-GCM Benchmark
        let crypto = OpenSslTlsHandler.runOfflineCryptoSelfTest(payloadBytes: 16384)
        if !crypto.ok {
            findings.append(BottleneckFinding(
                code: .wirelessRttJitter,
                severity: .critical,
                title: "OpenSSL Crypto Self-Test Failed",
                detail: String(format: "duration=%.2fms", crypto.durationMs),
                recommendation: "Verify OpenSSL bundle certificates (cert/privkey) and rebuild."
            ))
        }

        // 3. Video H.264 / HEVC NAL Parser + CMVideoFormatDescription Check
        let videoCheck = runOfflineVideoCheck()
        if !videoCheck.h264Ok || !videoCheck.hevcParsed {
            findings.append(BottleneckFinding(
                code: .localDecodeBacklog,
                severity: .warn,
                title: "Video Format Description Check Incomplete",
                detail: String(format: "h264Ok=%@, hevcParsed=%@, duration=%.2fms", "\(videoCheck.h264Ok)", "\(videoCheck.hevcParsed)", videoCheck.durationMs),
                recommendation: "Check VideoToolbox availability on this device."
            ))
        }

        // 4. Pure CPU Audio DSP Check (Never calls AVAudioEngine.start!)
        let dspCheck = runOfflineAudioDspCheck()
        if !dspCheck.ok {
            findings.append(BottleneckFinding(
                code: .localDecodeBacklog,
                severity: .warn,
                title: "Audio Float32 DSP Conversion Failed",
                detail: String(format: "duration=%.2fms", dspCheck.durationMs),
                recommendation: "Check Int16-to-Float32 PCM conversion path."
            ))
        }

        let audioSession = AVAudioSession.sharedInstance()
        let sessionSampleRate = audioSession.sampleRate
        let ioBufferMs = audioSession.ioBufferDuration * 1000.0
        let outputLatencyMs = audioSession.outputLatency * 1000.0
        let routeDesc = audioSession.currentRoute.outputs.map { "\($0.portName) [\($0.portType.rawValue)]" }.joined(separator: ", ")

        // 5. Screen, Thermal & Memory
        let maxFps = UIScreen.main.maximumFramesPerSecond
        let thermal = ProcessInfo.processInfo.thermalState
        let physMemGb = Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0)
        let appMemMb = Self.currentResidentMemoryMB()

        if thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
            findings.append(BottleneckFinding(
                code: .thermalThrottling,
                severity: .warn,
                title: "Elevated Thermal State at Idle",
                detail: "Thermal=\(DiagnosticBottleneckAnalyzer.thermalName(thermal))",
                recommendation: "Allow iPad to cool before long projection sessions."
            ))
        }

        if findings.isEmpty {
            findings.append(BottleneckFinding(
                code: .systemHealthy,
                severity: .pass,
                title: "All Offline Subsystems Ready",
                detail: String(format: "Crypto=%.2fms, VideoNAL=%.2fms, AudioDSP=%.2fms", crypto.durationMs, videoCheck.durationMs, dspCheck.durationMs),
                recommendation: "Device hardware, crypto, video parser, and audio DSP passed."
            ))
        }

        let overall = DiagnosticBottleneckAnalyzer.overallStatus(for: findings)
        let endedAt = Date()
        let capturedLogs = AppLog.shared.logs(since: startCursor, maxLines: 4000)

        var lines: [String] = []
        lines.append("=== CARAUTOPAD HOME SYSTEM SELF-TEST ===")
        lines.append("Status: \(overall.rawValue)")
        lines.append("Timestamp: \(ISO8601DateFormatter().string(from: endedAt))")
        lines.append("Device: \(UIDevice.current.model) (\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)) | MaxFPS=\(maxFps)Hz")
        lines.append(String(format: "Memory: Resident=%.1f MB / Physical=%.2f GB | Thermal=%@", appMemMb, physMemGb, DiagnosticBottleneckAnalyzer.thermalName(thermal)))
        lines.append("Network: WiFi=\(netSnap.hasWifiInterface) | LocalIP=\(netSnap.localIpv4 ?? "none") | Gateway=\(netSnap.gatewayIpv4 ?? "none")")
        lines.append(String(format: "OpenSSL AES-128-GCM 16KB + Cert: ok=%@ (%.3f ms)", "\(crypto.ok)", crypto.durationMs))
        lines.append(String(format: "Video NAL + CMFormatDesc: h264=%@ hevcParsed=%@ (%.3f ms)", "\(videoCheck.h264Ok)", "\(videoCheck.hevcParsed)", videoCheck.durationMs))
        lines.append(String(format: "Audio DSP Soft-Limiter (CPU-only): ok=%@ (%.3f ms)", "\(dspCheck.ok)", dspCheck.durationMs))
        lines.append(String(format: "AudioSession (read-only): %.0f Hz | ioBuf=%.1f ms | outLat=%.1f ms | route=%@", sessionSampleRate, ioBufferMs, outputLatencyMs, routeDesc.isEmpty ? "None" : routeDesc))
        lines.append("")
        lines.append("--- Findings ---")
        for f in findings {
            lines.append("[\(f.severity.rawValue)] \(f.code.rawValue): \(f.title)")
            lines.append("  Detail: \(f.detail)")
            lines.append("  Advice: \(f.recommendation)")
        }

        AppLog.i("[SELF-TEST] Completed Home Offline System Self-Test -> \(overall.rawValue)", tag: "DiagnosticTest")

        return DiagnosticTestReport(
            mode: .homeSelfTest,
            startedAt: startedAt,
            endedAt: endedAt,
            overallStatus: overall,
            findings: findings,
            summaryText: lines.joined(separator: "\n"),
            rawLogsText: capturedLogs.lines.joined(separator: "\n"),
            truncatedLogCount: capturedLogs.truncatedCount
        )
    }

    private func runOfflineVideoCheck() -> (h264Ok: Bool, hevcParsed: Bool, durationMs: Double) {
        let start = ProcessInfo.processInfo.systemUptime
        // Minimal valid Baseline 3.0 H.264 SPS + PPS + IDR Annex-B
        let h264Sample = Data([
            0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0xC0, 0x1E, 0xD9, 0x00, 0x78, 0x02, 0x27, 0xE5, 0x84, 0x00, 0x00, 0x03, 0x00, 0x04, 0x00, 0x00, 0x03, 0x00, 0xF0, 0x3C, 0x60, 0xC9, 0x20,
            0x00, 0x00, 0x00, 0x01, 0x68, 0xCE, 0x3C, 0x80,
            0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x21
        ])
        let h264Sets = H264NALParser.h264ParameterSets(from: h264Sample)
        var h264FormatOk = false
        if let sps = h264Sets.sps, let pps = h264Sets.pps {
            let spsBytes = [UInt8](sps)
            let ppsBytes = [UInt8](pps)
            spsBytes.withUnsafeBufferPointer { spsPtr in
                ppsBytes.withUnsafeBufferPointer { ppsPtr in
                    var pointers: [UnsafePointer<UInt8>] = [spsPtr.baseAddress!, ppsPtr.baseAddress!]
                    var sizes: [Int] = [spsBytes.count, ppsBytes.count]
                    var fmt: CMFormatDescription?
                    let status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: kCFAllocatorDefault,
                        parameterSetCount: 2,
                        parameterSetPointers: &pointers,
                        parameterSetSizes: &sizes,
                        nalUnitHeaderLength: 4,
                        formatDescriptionOut: &fmt
                    )
                    h264FormatOk = (status == noErr && fmt != nil)
                }
            }
        }

        // Minimal HEVC VPS + SPS + PPS + IDR NAL headers for parser check
        let hevcSample = Data([
            0x00, 0x00, 0x00, 0x01, 0x40, 0x01, 0x0C, 0x01,
            0x00, 0x00, 0x00, 0x01, 0x42, 0x01, 0x01, 0x01,
            0x00, 0x00, 0x00, 0x01, 0x44, 0x01, 0xC1, 0x72,
            0x00, 0x00, 0x00, 0x01, 0x26, 0x01, 0xAF, 0x00
        ])
        let hevcSets = H264NALParser.hevcParameterSets(from: hevcSample)
        let hevcParsed = (hevcSets.vps != nil && hevcSets.sps != nil && hevcSets.pps != nil)
        let elapsedMs = max(0.001, (ProcessInfo.processInfo.systemUptime - start) * 1000.0)
        return (h264FormatOk, hevcParsed, elapsedMs)
    }

    private func runOfflineAudioDspCheck() -> (ok: Bool, durationMs: Double) {
        let start = ProcessInfo.processInfo.systemUptime
        let pcm = AudioStreamTester.generateSineWavePCM(
            sampleRate: 48000,
            channelCount: 2,
            frequencyHz: 440.0,
            durationSeconds: 0.1
        )
        let buffer = PCMAudioPlayer.convertInt16PCMToFloat32Buffer(pcm, sampleRate: 48000, channels: 2, gain: 2.375)
        let split = PCMAudioPlayer.splitChannelGain(1.5)
        let ok = (!pcm.isEmpty && buffer != nil && split.effectiveGain > 1.0)
        let elapsedMs = max(0.001, (ProcessInfo.processInfo.systemUptime - start) * 1000.0)
        return (ok, elapsedMs)
    }

    // MARK: - Mode B: Live 15s Projection Benchmark

    public func startLiveProjectionTest(
        durationSeconds: TimeInterval = 15.0,
        connectionManager: ConnectionManager,
        videoRenderer: H264VideoRendererView,
        onProgress: @escaping (Int) -> Void,
        onCompletion: @escaping (DiagnosticTestReport) -> Void
    ) {
        DispatchQueue.main.async {
            if self.isRunningLiveTest {
                self.stopEarly()
            }

            self.isRunningLiveTest = true
            self.liveDurationSeconds = max(1.0, durationSeconds)
            self.liveStartDate = Date()
            self.liveStartUptime = ProcessInfo.processInfo.systemUptime
            self.liveStartCursor = AppLog.shared.currentLogCursor()
            self.liveStartDiag = videoRenderer.currentDiagnostics
            self.liveStartThermal = ProcessInfo.processInfo.thermalState
            self.activeConnectionManager = connectionManager
            self.activeVideoRenderer = videoRenderer
            self.progressHandler = onProgress
            self.completionHandler = onCompletion

            self.lock.lock()
            self.rttSamplesMs.removeAll()
            self.touchSamples.removeAll()
            self.video1sSamples.removeAll()
            self.hitchSamples.removeAll()
            self.audioBufferDepthSamplesMs.removeAll()
            self.memoryMbSamples.removeAll()
            self.lock.unlock()

            // Backup & enable all 5 DebugLogCategories for the test window
            self.savedLogCategoryStates.removeAll()
            for cat in DebugLogCategory.allCases {
                self.savedLogCategoryStates[cat] = ProjectionSettings.isDebugCategoryEnabled(cat)
                ProjectionSettings.setDebugCategory(cat, enabled: true)
            }

            AppLog.i("[LIVE-TEST] Started \(Int(self.liveDurationSeconds))s live projection benchmark", tag: "DiagnosticTest")

            connectionManager.onPingRttSample = { [weak self] rttMs in
                guard let self else { return }
                self.lock.lock()
                self.rttSamplesMs.append(rttMs)
                self.lock.unlock()
            }
            connectionManager.onTouchLatencySample = { [weak self] sample in
                guard let self else { return }
                self.lock.lock()
                self.touchSamples.append(sample)
                self.lock.unlock()
            }
            videoRenderer.onVideo1sTelemetrySample = { [weak self] sample in
                guard let self else { return }
                self.lock.lock()
                self.video1sSamples.append(sample)
                self.lock.unlock()
            }
            videoRenderer.onVideoHitchDetected = { [weak self] sample in
                guard let self else { return }
                self.lock.lock()
                self.hitchSamples.append(sample)
                self.lock.unlock()
            }

            onProgress(Int(self.liveDurationSeconds.rounded()))
            connectionManager.sendPingRequest()

            self.liveTimer?.invalidate()
            self.liveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.handleLiveTick()
            }
        }
    }

    private func handleLiveTick() {
        guard isRunningLiveTest else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - liveStartUptime
        let remaining = max(0, Int(ceil(liveDurationSeconds - elapsed)))

        lock.lock()
        audioBufferDepthSamplesMs.append(PCMAudioPlayer.shared.mediaBufferDepthMs)
        memoryMbSamples.append(Self.currentResidentMemoryMB())
        lock.unlock()

        if activeConnectionManager?.state == .running {
            activeConnectionManager?.sendPingRequest()
        } else {
            finishLiveTest(reason: "connection-ended")
            return
        }

        progressHandler?(remaining)
        if elapsed >= liveDurationSeconds {
            finishLiveTest(reason: "completed")
        }
    }

    public func stopEarly() {
        DispatchQueue.main.async {
            guard self.isRunningLiveTest else { return }
            self.finishLiveTest(reason: "stopped-early")
        }
    }

    public func handleConnectionDroppedIfTesting() {
        DispatchQueue.main.async {
            guard self.isRunningLiveTest else { return }
            self.finishLiveTest(reason: "connection-dropped")
        }
    }

    private func finishLiveTest(reason: String) {
        guard isRunningLiveTest else { return }
        isRunningLiveTest = false
        liveTimer?.invalidate()
        liveTimer = nil

        activeConnectionManager?.onPingRttSample = nil
        activeConnectionManager?.onTouchLatencySample = nil
        activeVideoRenderer?.onVideo1sTelemetrySample = nil
        activeVideoRenderer?.onVideoHitchDetected = nil

        // Restore original DebugLogCategory flags
        for (cat, wasEnabled) in savedLogCategoryStates {
            ProjectionSettings.setDebugCategory(cat, enabled: wasEnabled)
        }
        savedLogCategoryStates.removeAll()

        let endDiag = activeVideoRenderer?.currentDiagnostics
        let startDiag = liveStartDiag
        let qDropsDelta = max(0, (endDiag?.queueDrops ?? 0) - (startDiag?.queueDrops ?? 0))
        let nrDropsDelta = max(0, (endDiag?.notReadyDrops ?? 0) - (startDiag?.notReadyDrops ?? 0))
        let idrDropsDelta = max(0, (endDiag?.awaitingIDRDrops ?? 0) - (startDiag?.awaitingIDRDrops ?? 0))
        let layerFailDelta = max(0, (endDiag?.layerFailures ?? 0) - (startDiag?.layerFailures ?? 0))

        lock.lock()
        let rtts = rttSamplesMs
        let touches = touchSamples
        let v1s = video1sSamples
        let hitches = hitchSamples
        let audDepths = audioBufferDepthSamplesMs
        let mems = memoryMbSamples
        lock.unlock()

        let targetFps = ProjectionSettings.effectiveFpsLimit == .fps60 ? 60 : 30
        let rxFpsValues = v1s.map { Double($0.netFps) }
        let rxFpsAvg = rxFpsValues.isEmpty ? 0.0 : rxFpsValues.reduce(0, +) / Double(rxFpsValues.count)
        let rxFpsMin = v1s.map(\.netFps).min() ?? 0
        let enqFpsAvg = v1s.isEmpty ? 0.0 : v1s.map { Double($0.enqFps) }.reduce(0, +) / Double(v1s.count)
        let rxMbpsAvg = v1s.isEmpty ? 0.0 : v1s.map(\.rxMbps).reduce(0, +) / Double(v1s.count)
        let netGapMaxMs = v1s.map(\.netGapMaxMs).max() ?? 0.0
        let renderGapMaxMs = v1s.map(\.renderGapMaxMs).max() ?? 0.0
        let parseMaxMs = v1s.map(\.parseMaxMs).max() ?? 0.0
        let layerWaitCount = v1s.reduce(0) { $0 + $1.layerWaitCount }

        let rttStats = Self.stats(rtts)
        let touchQueueStats = Self.stats(touches.map(\.queueWaitMs))
        let touchTxStats = Self.stats(touches.map(\.totalTxMs))
        let touchEncStats = Self.stats(touches.map(\.tlsEncryptSendMs))
        let endThermal = ProcessInfo.processInfo.thermalState

        let input = LiveBenchmarkInput(
            targetFps: targetFps,
            rxFpsAvg: rxFpsAvg,
            rxFpsMin: rxFpsMin,
            netGapMaxMs: netGapMaxMs,
            rttP95Ms: rttStats.p95,
            rttMaxMs: rttStats.max,
            rttJitterMs: rttStats.jitter,
            parseMaxMs: parseMaxMs,
            layerWaitCount: layerWaitCount,
            hitchCount: hitches.count,
            qDropsDelta: qDropsDelta,
            notReadyDropsDelta: nrDropsDelta,
            awaitingIDRDropsDelta: idrDropsDelta,
            touchQueueWaitP95Ms: touchQueueStats.p95,
            touchTotalTxP95Ms: touchTxStats.p95,
            startThermalState: liveStartThermal,
            endThermalState: endThermal
        )

        let findings = DiagnosticBottleneckAnalyzer.analyze(input)
        let overall = DiagnosticBottleneckAnalyzer.overallStatus(for: findings)
        let endedAt = Date()

        AppLog.i("[LIVE-TEST] Finished (\(reason)) -> \(overall.rawValue) | hitches=\(hitches.count) rttP95=\(String(format: "%.1f", rttStats.p95))ms", tag: "DiagnosticTest")
        let capturedLogs = AppLog.shared.logs(since: liveStartCursor, maxLines: 4000)

        var lines: [String] = []
        lines.append("=== CARAUTOPAD 15S LIVE PROJECTION BENCHMARK ===")
        lines.append("Status: \(overall.rawValue) | Reason: \(reason)")
        lines.append("Window: \(ISO8601DateFormatter().string(from: liveStartDate)) -> \(ISO8601DateFormatter().string(from: endedAt)) (\(String(format: "%.1fs", endedAt.timeIntervalSince(liveStartDate))))")
        lines.append("Codec/Config: \(endDiag?.activeCodec ?? "Unknown") | Target=\(targetFps)fps | Smooth=\(ProjectionSettings.motionBlurMode.shortTitle) | AudioOut=\(ProjectionSettings.audioOutputTarget.title)")
        lines.append(String(format: "Video 1s (%d samples): rxAvg=%.1ffps (min=%dfps) | enqAvg=%.1ffps | rxMbpsAvg=%.2fMbps", v1s.count, rxFpsAvg, rxFpsMin, enqFpsAvg, rxMbpsAvg))
        lines.append(String(format: "Video Gaps/Drops: netGapMax=%.1fms | renderGapMax=%.1fms | parseMax=%.2fms | layerWait=%d | hitches=%d | drops(q=%d,nr=%d,idr=%d,fail=%d)", netGapMaxMs, renderGapMaxMs, parseMaxMs, layerWaitCount, hitches.count, qDropsDelta, nrDropsDelta, idrDropsDelta, layerFailDelta))
        lines.append(String(format: "Ping RTT (%d samples): min=%.1fms avg=%.1fms p95=%.1fms max=%.1fms jitter=%.1fms", rtts.count, rttStats.min, rttStats.avg, rttStats.p95, rttStats.max, rttStats.jitter))
        lines.append(String(format: "Touch Pipeline (%d events): queueWait(avg=%.2f p95=%.2f max=%.2f) | tlsSend(avg=%.2f p95=%.2f) | totalTx(avg=%.2f p95=%.2f max=%.2f) ms", touches.count, touchQueueStats.avg, touchQueueStats.p95, touchQueueStats.max, touchEncStats.avg, touchEncStats.p95, touchTxStats.avg, touchTxStats.p95, touchTxStats.max))
        let audAvg = audDepths.isEmpty ? 0 : audDepths.reduce(0, +) / audDepths.count
        let memAvg = mems.isEmpty ? Self.currentResidentMemoryMB() : mems.reduce(0, +) / Double(mems.count)
        lines.append(String(format: "Audio/System: audioBufAvg=%dms | MemAvg=%.1fMB | Thermal=%@ -> %@", audAvg, memAvg, DiagnosticBottleneckAnalyzer.thermalName(liveStartThermal), DiagnosticBottleneckAnalyzer.thermalName(endThermal)))
        lines.append("")
        lines.append("--- Bottleneck Attribution ---")
        for f in findings {
            lines.append("[\(f.severity.rawValue)] \(f.code.rawValue): \(f.title)")
            lines.append("  Detail: \(f.detail)")
            lines.append("  Advice: \(f.recommendation)")
        }

        let report = DiagnosticTestReport(
            mode: .liveProjectionTest(durationSeconds: liveDurationSeconds),
            startedAt: liveStartDate,
            endedAt: endedAt,
            overallStatus: overall,
            findings: findings,
            summaryText: lines.joined(separator: "\n"),
            rawLogsText: capturedLogs.lines.joined(separator: "\n"),
            truncatedLogCount: capturedLogs.truncatedCount
        )

        let cb = completionHandler
        completionHandler = nil
        progressHandler = nil
        cb?(report)
    }

    // MARK: - Helpers

    public static func stats(_ values: [Double]) -> (min: Double, avg: Double, p95: Double, max: Double, jitter: Double) {
        guard !values.isEmpty else { return (0, 0, 0, 0, 0) }
        let sorted = values.sorted()
        let minVal = sorted.first ?? 0
        let maxVal = sorted.last ?? 0
        let avgVal = sorted.reduce(0, +) / Double(sorted.count)
        let p95Idx = min(sorted.count - 1, max(0, Int(ceil(Double(sorted.count) * 0.95)) - 1))
        let p95Val = sorted[p95Idx]
        return (minVal, avgVal, p95Val, maxVal, max(0, p95Val - minVal))
    }

    public static func currentResidentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.resident_size) / (1024.0 * 1024.0)
    }
}
