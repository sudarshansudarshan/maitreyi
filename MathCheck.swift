// MathCheck — reads handwritten maths from the Mac's camera and checks it.
// Engines: Apple on-device model (Foundation Models, macOS 27) or MiniMax (API key baked into Info.plist at build time).

import SwiftUI
import AVFoundation
import CoreImage
import AppKit
#if !NO_APPLE && canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Config

enum Config {
    static func plist(_ key: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    static var miniMaxKey: String { plist("MiniMaxAPIKey") }
    static var miniMaxModel: String { let m = plist("MiniMaxModel"); return m.isEmpty ? "MiniMax-M3" : m }
    static var miniMaxEndpoint: URL {
        URL(string: plist("MiniMaxEndpoint")) ?? URL(string: "https://api.minimax.io/v1/chat/completions")!
    }
    static var appleEngineCompiled: Bool {
        #if !NO_APPLE && canImport(FoundationModels)
        return true
        #else
        return false
        #endif
    }
}

enum Engine: String, CaseIterable, Identifiable {
    case apple = "Apple (on-device)"
    case minimax = "MiniMax"
    var id: String { rawValue }
}

let systemPrompt = """
You are a careful mathematics teacher. You are shown a camera photo of a sheet of paper with handwritten mathematics.
The sheet may be rotated (even sideways or upside down) or seen at an angle: read it in its natural orientation.
Never invent content. If you cannot see handwritten maths, use the verdict "no_math"; if you cannot read it reliably, use "unreadable".
1. Read everything written on the sheet: the problem and every line of working. Transcribe it as plain text (use ^ for powers, / for fractions, sqrt() for roots).
2. Check each line of working for mathematical correctness, in order. A line is wrong if it does not follow from the previous line or contains an arithmetic or algebraic error.
3. Decide an overall verdict: "correct" (final answer and working right), "incorrect" (final answer wrong), "partially_correct" (answer right but a step is wrong, or work unfinished), "unreadable" (cannot read it), or "no_math" (no maths visible).
4. Give the correct final answer and a short explanation of the first mistake, if any.
Reply with ONLY one JSON object, no other text, in exactly this shape:
{"transcription": "...", "verdict": "correct|incorrect|partially_correct|unreadable|no_math", "steps": [{"line": "...", "ok": true, "note": "..."}], "correct_answer": "...", "explanation": "..."}
"""

// MARK: - Result model

struct StepCheck: Decodable, Identifiable {
    var id = UUID()
    let line: String
    let ok: Bool
    let note: String?
    enum CodingKeys: String, CodingKey { case line, ok, note }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        line = (try? c.decode(String.self, forKey: .line)) ?? ""
        if let b = try? c.decode(Bool.self, forKey: .ok) { ok = b }
        else if let s = try? c.decode(String.self, forKey: .ok) { ok = ["true", "yes", "correct", "ok"].contains(s.lowercased()) }
        else { ok = false }
        note = try? c.decode(String.self, forKey: .note)
    }
}

struct Verdict: Decodable {
    let transcription: String
    let verdict: String
    let steps: [StepCheck]
    let correctAnswer: String?
    let explanation: String?
    enum CodingKeys: String, CodingKey { case transcription, verdict, steps, correctAnswer = "correct_answer", explanation }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        transcription = (try? c.decode(String.self, forKey: .transcription)) ?? ""
        verdict = (try? c.decode(String.self, forKey: .verdict)) ?? "unknown"
        steps = (try? c.decode([StepCheck].self, forKey: .steps)) ?? []
        correctAnswer = try? c.decode(String.self, forKey: .correctAnswer)
        explanation = try? c.decode(String.self, forKey: .explanation)
    }

    static func parse(_ text: String) -> Verdict? {
        var t = text
        while let s = t.range(of: "<think>"),
              let e = t.range(of: "</think>", range: s.upperBound..<t.endIndex) {
            t.removeSubrange(s.lowerBound..<e.upperBound)
        }
        guard let a = t.firstIndex(of: "{"), let b = t.lastIndex(of: "}"), a < b,
              let data = String(t[a...b]).data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Verdict.self, from: data)
    }
}

struct CheckError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func userPrompt(_ question: String) -> String {
    let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
    return q.isEmpty
        ? "Check the handwritten maths in this photo."
        : "The problem being solved is: \(q)\nCheck the handwritten working in this photo."
}

// MARK: - Engines

enum AppleEngine {
    static func check(image: CGImage, question: String) async throws -> String {
        #if !NO_APPLE && canImport(FoundationModels)
        if #available(macOS 27.0, *) {
            let model = SystemLanguageModel.default
            guard case .available = model.availability else {
                throw CheckError(message: "Apple's on-device model is not available: \(model.availability). Check that Apple Intelligence is turned on in System Settings.")
            }
            let session = LanguageModelSession(instructions: systemPrompt)
            let text = userPrompt(question)
            let response = try await session.respond {
                text
                Attachment(image)
            }
            return response.content
        }
        #endif
        throw CheckError(message: "This build has no Apple on-device engine (needs macOS 27 SDK). Switch the engine to MiniMax.")
    }
}

enum MiniMaxEngine {
    static func check(jpeg: Data, question: String) async throws -> String {
        guard !Config.miniMaxKey.isEmpty else {
            throw CheckError(message: "No MiniMax API key is built into this app. Rebuild with ./build.sh after putting the key in minimax_key.txt.")
        }
        let body: [String: Any] = [
            "model": Config.miniMaxModel,
            "temperature": 0.1,
            "max_tokens": 32000,
            "thinking": ["type": "disabled"],
            "reasoning_split": true,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": [
                    ["type": "text", "text": userPrompt(question)],
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(jpeg.base64EncodedString())"]]
                ]]
            ]
        ]
        var req = URLRequest(url: Config.miniMaxEndpoint, timeoutInterval: 240)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(Config.miniMaxKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let bodyText = String(data: data, encoding: .utf8) ?? ""
        guard code == 200 else { throw CheckError(message: "MiniMax HTTP \(code): \(bodyText.prefix(400))") }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CheckError(message: "MiniMax sent an unreadable reply.")
        }
        if let base = obj["base_resp"] as? [String: Any], let sc = base["status_code"] as? Int, sc != 0 {
            throw CheckError(message: "MiniMax error \(sc): \(base["status_msg"] as? String ?? "")")
        }
        guard let choices = obj["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any] else {
            throw CheckError(message: "Unexpected MiniMax reply: \(bodyText.prefix(400))")
        }
        if let s = msg["content"] as? String { return s }
        if let parts = msg["content"] as? [[String: Any]] { return parts.compactMap { $0["text"] as? String }.joined() }
        return ""
    }
}

// MARK: - Camera

final class Camera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let previewLayer: AVCaptureVideoPreviewLayer
    @Published var status = "Starting camera…"
    @Published var devices: [AVCaptureDevice] = []
    @Published var selectedID = ""
    @Published var mirrorPreview = false { didSet { applyMirroring() } }

    private let queue = DispatchQueue(label: "mathcheck.camera")
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private let ciContext = CIContext()

    override init() {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspect
        super.init()
    }

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure(id: nil)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async {
                    if ok { self.configure(id: nil) } else { self.status = "Camera access denied." }
                }
            }
        default:
            status = "Camera access denied. Allow MathCheck in System Settings › Privacy & Security › Camera."
        }
    }

    private func discover() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.deskViewCamera, .continuityCamera, .builtInWideAngleCamera, .external],
            mediaType: .video, position: .unspecified).devices
    }

    private var observing = false
    private func observeDevices() {
        guard !observing else { return }
        observing = true
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.devicesChanged()
            }
        }
    }

    /// Switch to Desk View as soon as it appears; fall back if the current camera goes away.
    private func devicesChanged() {
        let list = discover()
        devices = list
        if let desk = list.first(where: { $0.deviceType == .deskViewCamera }) {
            if selectedID != desk.uniqueID { configure(id: desk.uniqueID) }
        } else if !list.contains(where: { $0.uniqueID == selectedID }) {
            configure(id: nil)
        }
    }

    func configure(id: String?) {
        observeDevices()
        let list = discover()
        devices = list
        guard let device = list.first(where: { $0.uniqueID == id })
                ?? list.first(where: { $0.deviceType == .deskViewCamera })
                ?? AVCaptureDevice.default(for: .video)
                ?? list.first else {
            status = "No camera found."
            return
        }
        let deskHint = list.contains(where: { $0.deviceType == .deskViewCamera })
            ? ""
            : "  ·  Desk View not available: bring your iPhone near the Mac (Continuity Camera) and it will switch automatically."
        selectedID = device.uniqueID
        queue.async {
            self.session.beginConfiguration()
            for input in self.session.inputs { self.session.removeInput(input) }
            if self.session.outputs.isEmpty {
                let out = AVCaptureVideoDataOutput()
                out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                out.alwaysDiscardsLateVideoFrames = true
                out.setSampleBufferDelegate(self, queue: self.queue)
                if self.session.canAddOutput(out) { self.session.addOutput(out) }
            }
            var errorText: String?
            do {
                let input = try AVCaptureDeviceInput(device: device)
                if self.session.canAddInput(input) { self.session.addInput(input) }
            } catch { errorText = error.localizedDescription }
            if self.session.canSetSessionPreset(.photo) { self.session.sessionPreset = .photo }
            else if self.session.canSetSessionPreset(.high) { self.session.sessionPreset = .high }
            self.session.commitConfiguration()
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async {
                self.status = errorText.map { "Camera error: \($0)" } ?? "Camera: \(device.localizedName)\(deskHint)"
                self.applyMirroring()
            }
        }
    }

    private func applyMirroring() {
        guard let c = previewLayer.connection, c.isVideoMirroringSupported else { return }
        c.automaticallyAdjustsVideoMirroring = false
        c.isVideoMirrored = mirrorPreview
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock(); latest = pb; lock.unlock()
    }

    /// Current frame, unmirrored (so writing reads the right way round), scaled to at most maxSide pixels.
    func snapshot(maxSide: CGFloat = 2400) -> (CGImage, Data)? {
        lock.lock(); let pb = latest; lock.unlock()
        guard let pb else { return nil }
        var image = CIImage(cvPixelBuffer: pb)
        let side = max(image.extent.width, image.extent.height)
        if side > maxSide {
            let s = maxSide / side
            image = image.transformed(by: CGAffineTransform(scaleX: s, y: s))
        }
        guard let cg = ciContext.createCGImage(image, from: image.extent),
              let jpeg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
        else { return nil }
        return (cg, jpeg)
    }
}

struct CameraPreview: NSViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.layer = layer
        v.wantsLayer = true
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - App state

@MainActor
final class AppModel: ObservableObject {
    let camera = Camera()
    @Published var engine: Engine = (!Config.miniMaxKey.isEmpty || !Config.appleEngineCompiled) ? .minimax : .apple
    @Published var question = ""
    @Published var busy = false
    @Published var result: Verdict?
    @Published var raw = ""
    @Published var error: String?
    @Published var sentImage: NSImage?
    @Published var lastEngine = ""
    @Published var autoCheck = false { didSet { setTimer() } }
    private var timer: Timer?
    private var currentTask: Task<Void, Never>?

    func stop() {
        currentTask?.cancel()
        currentTask = nil
        autoCheck = false
        busy = false
        error = "Stopped."
    }

    private func setTimer() {
        timer?.invalidate(); timer = nil
        guard autoCheck else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    func check() {
        guard !busy else { return }
        guard let snap = camera.snapshot() else {
            error = "No camera frame yet."
            return
        }
        let (raw0, _) = snap
        busy = true
        error = nil
        let engine = self.engine
        let question = self.question
        currentTask = Task {
            let started = Date()
            // Turn the photo upright first (on-device text recognition at 0/90/180/270°).
            let up = await Task.detached(priority: .userInitiated) { Uprighter.upright(raw0) }.value
            if Task.isCancelled { return }
            let cg = up.image
            sentImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            guard let jpeg = Uprighter.jpeg(cg) else {
                error = "Could not prepare the photo."
                busy = false; currentTask = nil
                return
            }
            let turned = up.degrees == 0 ? "" : ", turned \(up.degrees)°"
            do {
                let text: String
                switch engine {
                case .apple: text = try await AppleEngine.check(image: cg, question: question)
                case .minimax: text = try await MiniMaxEngine.check(jpeg: jpeg, question: question)
                }
                if Task.isCancelled { return }
                raw = text
                result = Verdict.parse(text)
                if result == nil { error = "Could not read the model's reply as JSON (shown below)." }
                lastEngine = "\(engine.rawValue), \(String(format: "%.1f", Date().timeIntervalSince(started))) s\(turned)"
                playSound()
            } catch {
                if Task.isCancelled { return }
                self.error = error.localizedDescription
                result = nil
            }
            busy = false
            currentTask = nil
        }
    }

    private func playSound() {
        switch result?.verdict.lowercased() {
        case "correct": NSSound(named: "Glass")?.play()
        case "incorrect": NSSound(named: "Basso")?.play()
        default: break
        }
    }
}

// MARK: - Views

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var camera: Camera

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 12) {
                ZStack {
                    Color.black
                    CameraPreview(layer: camera.previewLayer)
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                        .padding(40)
                    if model.busy {
                        ProgressView("Checking…")
                            .padding()
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))

                HStack {
                    Picker("Engine", selection: $model.engine) {
                        ForEach(Engine.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .frame(maxWidth: 240)
                    Picker("Camera", selection: Binding(get: { camera.selectedID }, set: { camera.configure(id: $0) })) {
                        ForEach(camera.devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                    }
                    .frame(maxWidth: 260)
                    Spacer()
                    if model.busy {
                        Button { model.stop() } label: {
                            Label("Stop  esc", systemImage: "stop.circle.fill")
                        }
                        .keyboardShortcut(.escape, modifiers: [])
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.large)
                    } else {
                        Button { model.check() } label: {
                            Label("Check  ⌘↩", systemImage: "checkmark.seal")
                        }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                }
                HStack {
                    TextField("Optional: the question, if it is not written on the sheet", text: $model.question)
                        .textFieldStyle(.roundedBorder)
                    Toggle("Mirror", isOn: $camera.mirrorPreview)
                    Toggle("Auto-check every 15 s", isOn: $model.autoCheck)
                }
                Text(camera.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding()
            .frame(minWidth: 580)

            Divider()

            ResultView()
                .frame(minWidth: 380, maxWidth: 500)
        }
        .onAppear { camera.start() }
    }
}

struct ResultView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let err = model.error {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.red)
                        .textSelection(.enabled)
                }
                if let r = model.result {
                    VerdictBanner(verdict: r.verdict)
                    if !model.lastEngine.isEmpty {
                        Text(model.lastEngine).font(.caption).foregroundStyle(.secondary)
                    }
                    section("What was read") {
                        Text(r.transcription).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    }
                    if !r.steps.isEmpty {
                        section("Step by step") {
                            ForEach(r.steps) { s in
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: s.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .foregroundStyle(s.ok ? Color.green : Color.red)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.line).font(.system(.body, design: .monospaced))
                                        if let n = s.note, !n.isEmpty {
                                            Text(n).font(.callout).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if let a = r.correctAnswer, !a.isEmpty {
                        section("Correct answer") { Text(a).textSelection(.enabled) }
                    }
                    if let e = r.explanation, !e.isEmpty {
                        section("Explanation") { Text(e).textSelection(.enabled) }
                    }
                } else if model.error == nil {
                    Text("Hold the sheet inside the dashed frame and press Check (⌘↩).")
                        .foregroundStyle(.secondary)
                }
                if model.result == nil && !model.raw.isEmpty {
                    section("Raw model reply") {
                        Text(model.raw).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                }
                if let img = model.sentImage {
                    section("Frame sent") {
                        Image(nsImage: img).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            content()
        }
    }
}

struct VerdictBanner: View {
    let verdict: String

    private var style: (String, String, Color) {
        switch verdict.lowercased() {
        case "correct": return ("Correct", "checkmark.seal.fill", .green)
        case "incorrect": return ("Incorrect", "xmark.seal.fill", .red)
        case "partially_correct": return ("Partly correct", "exclamationmark.triangle.fill", .orange)
        case "unreadable": return ("Can't read it", "eye.slash.fill", .gray)
        case "no_math": return ("No maths found", "questionmark.circle.fill", .gray)
        default: return (verdict, "questionmark.circle.fill", .gray)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: style.1).font(.system(size: 32))
            Text(style.0).font(.system(size: 28, weight: .bold))
        }
        .foregroundStyle(Color.white)
        .padding()
        .frame(maxWidth: .infinity)
        .background(style.2, in: RoundedRectangle(cornerRadius: 12))
    }
}

@main
struct MathCheckApp: App {
    @StateObject private var model = AppModel()
    var body: some Scene {
        WindowGroup("MathCheck") {
            ContentView(camera: model.camera)
                .environmentObject(model)
                .frame(minWidth: 1000, minHeight: 640)
        }
    }
}
