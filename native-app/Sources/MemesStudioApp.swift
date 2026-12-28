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
    @Published var busy = false
    @Published var stage = "Ready to import"
    @Published var detail = ""
    @Published var error: String?
    @Published var exports: [URL] = []
    private var task: Task<Void, Never>?
    private var pendingOutput: URL?
    private let fm = FileManager.default

    var canGenerate: Bool { reference != nil && modelsReady && !busy }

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
        let dir = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("References", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
        let target = dir.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        if copy { try fm.copyItem(at: source, to: target) } else { try fm.moveItem(at: source, to: target) }
        do {
            reference = try await ImportedVideoReference.inspect(url: target)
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
        modelsReady = missing.isEmpty && !qwenMissing
        if !modelsReady {
            error = "Model folder is incomplete. No video generation will run until both selected models are installed."
        } else { error = nil; detail = "Both resource folders detected. The full runtime is checked at generation." }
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
                let speech = try await OfflineSpeechAnalyzer.analyze(reference)
                self.detail = "Local speech analysis: \(speech.status.rawValue). Original audio is kept regardless."
                let documents = try self.fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                let output = self.pendingOutput ?? documents.appendingPathComponent("Exports", isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true)
                self.pendingOutput = output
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
                            .font(.headline)
                        HStack {
                            PhotosPicker(selection: $photos, matching: .videos) { Label("Photos", systemImage: "photo.on.rectangle") }
                            Button { chooseFile = true } label: { Label("Files", systemImage: "folder") }
                        }.buttonStyle(.bordered).disabled(model.busy)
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
                        Button("Choose model folder") { chooseModels = true }.buttonStyle(.bordered).disabled(model.busy)
                    }.padding(17).frame(maxWidth: .infinity, alignment: .leading).background(card, in: RoundedRectangle(cornerRadius: 18))
                    Button { model.generate() } label: {
                        Label("Generate 3 original variants", systemImage: "sparkles").font(.headline).padding(15)
                            .frame(maxWidth: .infinity).foregroundStyle(.white).background(accent, in: RoundedRectangle(cornerRadius: 14))
                    }.disabled(!model.canGenerate).opacity(model.canGenerate ? 1 : 0.4)
                    if model.busy {
                        ProgressView().tint(accent)
                        Button("Stop", role: .destructive) { model.stop() }
                    }
                    Text(model.stage).font(.subheadline)
                    Text(model.detail).font(.caption).foregroundStyle(.secondary)
                    if let error = model.error { Text(error).font(.subheadline).foregroundStyle(.red) }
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
                .onChange(of: photos) { _, value in if let value { Task { await model.importPhoto(value); photos = nil } } }
                .fileImporter(isPresented: $chooseFile, allowedContentTypes: [.movie]) { result in
                    if case .success(let url) = result { Task { await model.importFile(url) } }
                    else if case .failure(let error) = result { model.error = error.localizedDescription }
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
