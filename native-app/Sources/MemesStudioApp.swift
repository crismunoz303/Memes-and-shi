import SwiftUI
import PhotosUI
import Photos
import AVKit
import UniformTypeIdentifiers
import CoreTransferable
import MemesNative

struct ImportedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { item in SentTransferredFile(item.url) } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return ImportedMovie(url: dest)
        }
    }
}

@MainActor
final class StudioModel: ObservableObject {
    @Published var reference: ImportedVideoReference?
    @Published var sourceName = "Choose your reference"
    @Published var modelRoot: URL?
    @Published var modelsReady = false
    @Published var qwenPresent = false
    @Published var qwenDiagnosticPassed = false
    @Published var diagnosticReport: String?
    @Published var busy = false
    @Published var stage = "Ready to import"
    @Published var detail = ""
    @Published var error: String?
    @Published var exports: [URL] = []
    private var task: Task<Void, Never>?
    private var pendingOutput: URL?
    private var session: LocalStudioSession?
    private var restored = false
    private let fm = FileManager.default

    var canGenerate: Bool { reference != nil && modelsReady && !busy }

    #if DEBUG && targetEnvironment(simulator)
    // Explicit simulator-only harness. Uses the real production import entry;
    // excluded completely from the shipped Release IPA.
    func importSmokeFixture(valid: Bool) async {
        guard ProcessInfo.processInfo.arguments.contains("--ui-smoke") else { return }
        let name = valid ? "UI-smoke-reference.mp4" : "UI-smoke-invalid.mp4"
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at:url) }
        do {
            let data = valid ? Data(base64Encoded:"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")! : Data("invalid synthetic video".utf8)
            try data.write(to:url,options:.atomic)
            await importFile(url)
        } catch { self.error=error.localizedDescription }
    }
    #endif

    func restore() async {
        guard !restored else { return }
        restored = true
        useLocalModels()
        busy = true
        defer { busy = false }
        do {
            guard let saved = try LocalStudioSession.load() else { return }
            let url = try LocalStudioSession.references().appendingPathComponent(saved.referenceFile)
            let inspected = try await ImportedVideoReference.inspect(url: url)
            guard inspected.sha256 == saved.referenceSHA256 else { throw VideoProjectError.referenceChanged }
            reference = inspected
            sourceName = saved.sourceName
            session = saved
            stage = "Reference restored"
            if let output = try saved.outputDirectory() {
                if fm.fileExists(atPath: output.path) {
                    exports = try await VideoProjectGenerator.recoverCompleted(reference: inspected, outputDirectory: output)
                    stage = "Three verified videos restored"
                } else {
                    pendingOutput = output
                    stage = "Interrupted project restored. Generate to resume."
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    func useLocalModels() {
        guard !busy else { return }
        do { selectModelDirectory(try LocalStudioSession.models()) }
        catch { self.error = error.localizedDescription }
    }

    func importPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let video = try await item.loadTransferable(type: ImportedMovie.self) else { return }
            try await importReference(video.url, copy: false)
        } catch { self.error = error.localizedDescription }
    }

    func importFile(_ url: URL) async {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do { try await importReference(url, copy: true) }
        catch { self.error = error.localizedDescription }
    }

    private func importReference(_ source: URL, copy: Bool) async throws {
        guard !busy else { return }
        let dir = try LocalStudioSession.references(fm)
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
        let target = dir.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        if copy { try fm.copyItem(at: source, to: target) } else { try fm.moveItem(at: source, to: target) }
        do {
            let inspected = try await ImportedVideoReference.inspect(url: target)
            let record = LocalStudioSession(referenceFile: target.lastPathComponent,
                sourceName: source.lastPathComponent, referenceSHA256: inspected.sha256)
            try record.save()
            session = record
            reference = inspected
            sourceName = source.lastPathComponent
            exports = []
            pendingOutput = nil
            error = nil
            stage = "Reference imported"
            detail = "Your original audio stays with every new video."
        } catch { try? fm.removeItem(at: target); throw error }
    }

    func selectModelDirectory(_ root: URL) {
        let scope = root.startAccessingSecurityScopedResource()
        defer { if scope { root.stopAccessingSecurityScopedResource() } }
        let wan = root.appendingPathComponent("wan", isDirectory: true)
        let qwen = root.appendingPathComponent("qwen", isDirectory: true)
        let tokenizer = root.appendingPathComponent("qwen-tokenizer", isDirectory: true)
        var missing = Wan22Pipeline.missingResources(at: wan)
        if !fm.fileExists(atPath: wan.appendingPathComponent(ModelResourceManifest.fileName).path) { missing.append(ModelResourceManifest.fileName) }
        let required = [qwen.appendingPathComponent("qwen3_vl_2b_stateful_chunks/embed_weight.bin"),
                        tokenizer.appendingPathComponent("tokenizer.json")]
        let qwenMissing = required.contains { !fm.fileExists(atPath: $0.path) }
        modelRoot = root
        qwenPresent = !qwenMissing
        qwenDiagnosticPassed = false
        modelsReady = missing.isEmpty && qwenPresent && WanRuntimeInstaller.available
        diagnosticReport = nil
        error = nil
        if modelsReady { detail = "Both model folders detected. Files are checked before generation." }
        else if qwenPresent { detail = "Qwen files detected. Test Qwen before installing the larger video model." }
        else { detail = "Move the selected model folders into On My iPhone → Memes & Shi → Models, then refresh." }
    }

    func installQwen() {
        guard !busy else { return }
        busy = true; error = nil; diagnosticReport = nil
        stage = "Preparing one-time Qwen download"
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.busy = false; self.task = nil }
            do {
                let root = try LocalStudioSession.models()
                try await QwenAssetInstaller.install(root: root) { [weak self] progress in
                    Task { @MainActor in
                        guard let self, self.busy else { return }
                        self.stage = "Downloading and verifying Qwen \(progress.completedFiles)/\(progress.totalFiles)"
                        self.detail = String(format: "%.2f / %.2f GB verified", Double(progress.completedBytes)/1e9, Double(progress.totalBytes)/1e9)
                    }
                }
                self.selectModelDirectory(root)
                self.stage = "Qwen files verified. Run the local inference test."
            } catch is CancellationError {
                self.stage = "Stopped. Verified files will be kept for next time."
            } catch {
                if Task.isCancelled {
                    self.stage = "Stopped. Verified files will be kept for next time."
                } else {
                    self.error = error.localizedDescription
                    self.stage = "Download not completed. Verified files remain local."
                }
            }
        }
    }

    func installWan(from folder: URL? = nil) {
        guard !busy, qwenDiagnosticPassed, WanRuntimeInstaller.available,
              folder != nil || WanRuntimeInstaller.downloadAvailable else { return }
        busy = true; error = nil; stage = folder == nil ? "Downloading verified runtime" : "Verifying runtime archives"
        task = Task { [weak self] in
            guard let self else { return }
            let scope = folder?.startAccessingSecurityScopedResource() ?? false
            defer {
                if scope { folder?.stopAccessingSecurityScopedResource() }
                self.busy = false; self.task = nil
            }
            do {
                let root = try LocalStudioSession.models()
                let update: @Sendable (WanRuntimeInstaller.Progress)->Void = { [weak self] progress in
                    Task { @MainActor in
                        guard let self, self.busy else { return }
                        self.stage = "Verifying and installing FastWan \(progress.completedShards)/\(progress.totalShards)"
                        self.detail = String(format:"%.2f / %.2f GB verified",Double(progress.completedBytes)/1e9,Double(progress.totalBytes)/1e9)
                    }
                }
                if let folder { try await WanRuntimeInstaller.install(from:folder,to:root,progress:update) }
                else { try await WanRuntimeInstaller.download(to:root,progress:update) }
                self.selectModelDirectory(root)
                self.stage = "FastWan runtime files verified"
            } catch {
                if Task.isCancelled { self.stage = "Stopped. Verified runtime files are retained." }
                else { self.error = error.localizedDescription; self.stage = "Runtime installation did not complete." }
            }
        }
    }

    func testQwen() {
        guard qwenPresent, !busy, let root = modelRoot else { return }
        busy = true; error = nil; diagnosticReport = nil; qwenDiagnosticPassed = false
        stage = "Verifying Qwen files and running real inference"
        task = Task { [weak self] in
            guard let self else { return }
            let access = root.startAccessingSecurityScopedResource()
            defer {
                if access { root.stopAccessingSecurityScopedResource() }
                self.busy = false; self.task = nil
            }
            do {
                let qwen = root.appendingPathComponent("qwen", isDirectory: true)
                let tokenizer = root.appendingPathComponent("qwen-tokenizer", isDirectory: true)
                let report = try await QwenHealthCheck.run(modelDirectory: qwen, tokenizerDirectory: tokenizer)
                self.qwenDiagnosticPassed = report.passed
                self.diagnosticReport = "Text: \(report.textResponse)\nRed: \(report.redResponse)\nBlue: \(report.blueResponse)\nCompute: \(report.devices.joined(separator: ", "))"
                self.stage = report.passed ? "Qwen passed real local inference" : "Qwen failed real local inference"
                self.detail = report.passed ? "Qwen passed. The full video model still requires separate testing." : "Do not install the larger video model yet. Share this diagnostic result."
            } catch is CancellationError { self.stage = "Diagnostic stopped" }
            catch { self.error = error.localizedDescription; self.stage = "Diagnostic not completed" }
        }
    }

    func generate() {
        guard canGenerate, let reference, let root = modelRoot else { return }
        error = nil; busy = true; exports = []; stage = "Checking reference audio"
        task = Task { [weak self] in
            guard let self else { return }
            let access = root.startAccessingSecurityScopedResource()
            defer {
                if access { root.stopAccessingSecurityScopedResource() }
                self.busy = false
                self.task = nil
            }
            do {
                guard var saved = self.session else { throw VideoProjectError.referenceChanged }
                if self.pendingOutput == nil { saved.outputID = UUID().uuidString }
                guard let output = try saved.outputDirectory() else { throw VideoProjectError.checkpointMismatch }
                try saved.save()
                self.session = saved
                self.pendingOutput = output
                let speech = try await OfflineSpeechAnalyzer.analyze(reference)
                self.detail = "Local speech analysis: \(speech.status.rawValue). Original audio is kept regardless."
                self.exports = try await VideoProjectGenerator.create(reference: reference,
                    qwenModel: root.appendingPathComponent("qwen", isDirectory: true),
                    qwenTokenizer: root.appendingPathComponent("qwen-tokenizer", isDirectory: true),
                    wanModels: root.appendingPathComponent("wan", isDirectory: true),
                    transcriptBySegment: speech.textBySegment, outputDirectory: output) { [weak self] event in
                        Task { @MainActor in self?.updateProgress(event) }
                    }
                self.stage = "Three videos exported"
                self.pendingOutput = nil
            } catch is CancellationError {
                self.stage = "Stopped. Tap Generate to resume verified clips."
            } catch {
                self.error = error.localizedDescription
                self.stage = "Generation not completed"
            }
        }
    }

    func stop() { task?.cancel(); stage = "Stopping after the current operation" }

    private func updateProgress(_ event: VideoProjectGenerator.Progress) {
        guard busy else { return }
        switch event {
        case .analyzing: stage = "Analyzing the current reference with Qwen"
        case .generating(let variant, let segment, let segments, let phase):
            let base = "Variant \(variant)/3 · clip \(segment)/\(segments)"
            switch phase {
            case .encodingText(let layer, let total): stage = "\(base) · text \(layer)/\(total)"
            case .denoising(let step, let totalSteps, let block, let totalBlocks):
                stage = "\(base) · diffusion \(step)/\(totalSteps), stage \(block)/\(totalBlocks)"
            case .decoding: stage = "\(base) · decoding frames"
            case .stageFinished: break
            }
        case .assembling(let variant): stage = "Assembling variant \(variant)/3 with original audio"
        }
    }

    func save(_ url: URL) {
        Task {
            do {
                let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                guard access == .authorized || access == .limited else { error = "Photos access was not allowed."; return }
                try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
                detail = "Saved to Photos."
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct StudioView: View {
    @StateObject private var model = StudioModel()
    @State private var photos: PhotosPickerItem?
    @State private var chooseFile = false
    @State private var chooseModels = false
    @State private var chooseWanArchives = false
    @State private var player: AVPlayer?
    private let accent = Color(red: 1, green: 0.27, blue: 0.24)
    private let card = Color(red: 0.10, green: 0.12, blue: 0.15)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("MEMES & SHI").font(.system(size: 33, weight: .black, design: .rounded))
                    Text("Original visuals. Your audio. On your iPhone.").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 12) {
                        Label(model.sourceName, systemImage: model.reference == nil ? "film" : "checkmark.circle.fill")
                            .font(.headline).accessibilityIdentifier("reference-name")
                        HStack {
                            PhotosPicker(selection: $photos, matching: .videos) { Label("Photos", systemImage: "photo.on.rectangle") }
                            Button { chooseFile = true } label: { Label("Files", systemImage: "folder") }
                        }.buttonStyle(.bordered).disabled(model.busy)
                        #if DEBUG && targetEnvironment(simulator)
                        if ProcessInfo.processInfo.arguments.contains("--ui-smoke") {
                            Button("Import synthetic UI fixture") { Task { await model.importSmokeFixture(valid:true) } }
                                .accessibilityIdentifier("import-ui-fixture").disabled(model.busy)
                            Button("Import malformed UI fixture") { Task { await model.importSmokeFixture(valid:false) } }
                                .accessibilityIdentifier("import-ui-invalid").disabled(model.busy)
                        }
                        #endif
                        if let r = model.reference {
                            Text(String(format: "%.1f seconds · %d clips per variant", r.timeline.sourceDuration, r.timeline.segments.count))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(17).frame(maxWidth: .infinity, alignment: .leading).background(card, in: RoundedRectangle(cornerRadius: 18))
                    VStack(alignment: .leading, spacing: 10) {
                        Label(model.modelsReady ? "Model folders detected" : "Install local models",
                              systemImage: model.modelsReady ? "checkmark.seal" : "externaldrive")
                            .font(.headline)
                        Text("Qwen3-VL 2B + FastWan2.2 TI2V-5B. The real model files are required; missing assets produce no fallback videos.")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button("Refresh local models") { model.useLocalModels() }
                            Button("Choose folder") { chooseModels = true }
                        }.buttonStyle(.bordered).disabled(model.busy)
                        Button("Download Qwen (3.12 GB, Wi-Fi)") { model.installQwen() }
                            .buttonStyle(.bordered).disabled(model.busy)
                        if WanRuntimeInstaller.available {
                            if WanRuntimeInstaller.downloadAvailable {
                                Button("Download verified FastWan (9.55 GB, Wi-Fi)") { model.installWan() }
                                    .buttonStyle(.bordered).disabled(model.busy || !model.qwenDiagnosticPassed)
                            }
                            Button("Install FastWan from verified archive folder") { chooseWanArchives = true }
                                .buttonStyle(.bordered).disabled(model.busy || !model.qwenDiagnosticPassed)
                            if !model.qwenDiagnosticPassed { Text("Pass the local Qwen inference test before installing FastWan.").font(.caption2) }
                        }
                        Button("Test Qwen only") { model.testQwen() }
                            .buttonStyle(.borderedProminent).disabled(model.busy || !model.qwenPresent)
                        Text("Test the 3.12 GB Qwen assets first. The much larger video model is not required for this diagnostic.")
                            .font(.caption2).foregroundStyle(.secondary)
                        if let report = model.diagnosticReport {
                            Text(report).font(.caption.monospaced()).textSelection(.enabled)
                            ShareLink(item: report) { Text("Share diagnostic") }
                        }
                    }.padding(17).frame(maxWidth: .infinity, alignment: .leading).background(card, in: RoundedRectangle(cornerRadius: 18))
                    Button { model.generate() } label: {
                        Label("Generate 3 original variants", systemImage: "sparkles").font(.headline).padding(15)
                            .frame(maxWidth: .infinity).foregroundStyle(.white).background(accent, in: RoundedRectangle(cornerRadius: 14))
                    }.disabled(!model.canGenerate).opacity(model.canGenerate ? 1 : 0.4).accessibilityIdentifier("generate-variants")
                    if model.busy {
                        ProgressView().tint(accent)
                        Button("Stop", role: .destructive) { model.stop() }
                    }
                    Text(model.stage).font(.subheadline).accessibilityIdentifier("studio-stage")
                    Text(model.detail).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("studio-detail")
                    if let error = model.error { Text(error).font(.subheadline).foregroundStyle(.red).accessibilityIdentifier("studio-error") }
                    Text("Exports").font(.title2.bold())
                    if model.exports.isEmpty { Text("No completed videos yet.").foregroundStyle(.secondary) }
                    ForEach(model.exports, id: \.self) { url in
                        VStack(alignment: .leading, spacing: 10) {
                            Button { player = AVPlayer(url: url) } label: {
                                Label(url.deletingPathExtension().lastPathComponent, systemImage: "play.circle.fill")
                            }
                            HStack {
                                Button("Save to Photos") { model.save(url) }
                                ShareLink(item: url) { Text("Share") }
                            }.buttonStyle(.bordered)
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(card, in: RoundedRectangle(cornerRadius: 14))
                    }
                }.padding(20)
            }.background(Color(red: 0.055, green: 0.067, blue: 0.086).ignoresSafeArea())
                .preferredColorScheme(.dark)
                .toolbar(.hidden, for: .navigationBar)
                .task { await model.restore() }
                .onChange(of: photos) { _, value in if let value { Task { await model.importPhoto(value); photos = nil } } }
                .fileImporter(isPresented: $chooseFile, allowedContentTypes: [.movie]) { result in
                    if case .success(let url) = result { Task { await model.importFile(url) } }
                    else if case .failure(let error) = result { model.error = error.localizedDescription }
                }
                .fileImporter(isPresented: $chooseWanArchives, allowedContentTypes: [.folder]) { result in
                    if case .success(let url) = result { model.installWan(from:url) }
                    else if case .failure(let error) = result { model.error=error.localizedDescription }
                }
                .fileImporter(isPresented: $chooseModels, allowedContentTypes: [.folder]) { result in
                    if case .success(let url) = result { model.selectModelDirectory(url) }
                    else if case .failure(let error) = result { model.error = error.localizedDescription }
                }
                .sheet(isPresented: Binding(get: { player != nil }, set: { if !$0 { player = nil } })) {
                    if let player { VideoPlayer(player: player).onAppear { player.play() }.padding() }
                }
        }
    }
}

@main
struct MemesStudioApp: App {
    var body: some Scene {
        WindowGroup { StudioView() }
    }
}
