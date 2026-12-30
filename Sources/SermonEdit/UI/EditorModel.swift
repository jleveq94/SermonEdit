import AppKit
import AVFoundation
import CoreImage
import Combine

struct ExportState {
    var isRunning = false
    var phase = ""
    /// Progress of the current step, 0...1.
    var progress = 0.0
    var message: String?
    var finishedFiles: [URL] = []

    // Live status
    var steps: [ExportStep] = []
    var currentStep = 0
    var startedAt: Date?
    var stepStartedAt: Date?
    var finishedAt: Date?
    /// The frame most recently rendered, and where it is in the video.
    var preview: CGImage?
    var previewTime: Double = 0
    /// Length of the video being rendered.
    var videoSeconds: Double = 0

    /// Progress of the whole export, 0...1 (doesn't jump back between steps).
    var overall: Double {
        let total = steps.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return progress }
        let done = steps.prefix(currentStep).reduce(0) { $0 + $1.weight }
        let now = currentStep < steps.count ? steps[currentStep].weight * min(max(progress, 0), 1) : 0
        return min(1, (done + now) / total)
    }

    var currentTitle: String {
        currentStep < steps.count ? steps[currentStep].title : phase
    }

    func elapsed(at now: Date = Date()) -> Double {
        guard let startedAt else { return 0 }
        return (finishedAt ?? now).timeIntervalSince(startedAt)
    }

    /// Estimated seconds left, once there's enough to go on.
    func remaining(at now: Date = Date()) -> Double? {
        let p = overall, e = elapsed(at: now)
        guard p > 0.02, e > 5 else { return nil }
        return e * (1 - p) / p
    }

    /// How many seconds of video are rendered per second (while rendering).
    func renderSpeed(at now: Date = Date()) -> Double? {
        guard currentStep < steps.count, steps[currentStep].isVideo, let s = stepStartedAt, videoSeconds > 0 else { return nil }
        let e = now.timeIntervalSince(s)
        guard e > 3, progress > 0.005 else { return nil }
        return progress * videoSeconds / e
    }

    /// Moves to the step a progress report belongs to.
    mutating func update(phase: String, progress: Double) {
        if let i = steps.firstIndex(where: { $0.phases.contains(phase) }), i >= currentStep {
            if i != currentStep { stepStartedAt = Date() }
            currentStep = i
        }
        self.phase = phase
        self.progress = phase == "Finishing" ? 1 : progress
    }
}

struct ExportStep: Identifiable {
    let id = UUID()
    var title: String
    /// Progress reports from the exporter that belong to this step.
    var phases: [String]
    /// Share of the total time it usually takes.
    var weight: Double
    var isVideo = false
}

@MainActor
final class EditorModel: ObservableObject {
    @Published var project = Project() { didSet { projectDidChange(from: oldValue) } }
    @Published private(set) var info: SourceInfo?
    @Published private(set) var sourceURL: URL?
    /// The project file being edited (nil = not saved as a project yet).
    @Published private(set) var projectURL: URL?
    @Published private(set) var recentProjects: [URL] = []
    @Published var currentTime: Double = 0
    /// Set while the playhead is in the outro bumper (seconds into it).
    @Published private(set) var outroTime: Double?
    @Published private(set) var isPlaying = false
    @Published var compareOriginal = false { didSet { pushRenderState() } }
    @Published var skipRemovedParts = true
    @Published var timelineZoom: Double = 1
    @Published private(set) var audioStatus: String?
    @Published private(set) var audioReady = false
    @Published var alertMessage: String?
    @Published var pendingCutStart: Double?
    @Published private(set) var thumbnails: [CGImage] = []
    @Published private(set) var availablePlugins: [AvailablePlugin] = []
    @Published var exportState = ExportState()
    /// Set while the white-balance eyedropper is waiting for a click in the viewer.
    @Published var colorPick: WhiteBalanceMath.Target?
    /// Where the last eyedropper sample was taken (0...1, top-left origin), for a brief marker.
    @Published var lastPickPoint: CGPoint?
    @Published private(set) var presetNames: [String] = []
    @Published var colorProfiles: [ColorMatchProfile] = []
    @Published var showColorMatch = false
    @Published var showScopes = UserDefaults.standard.bool(forKey: "showScopes") {
        didSet { UserDefaults.standard.set(showScopes, forKey: "showScopes") }
    }

    let player = AVPlayer()
    let renderer = FrameRenderer()
    let audio = AudioPreviewEngine()

    private var pluginUnits: [UUID: AVAudioUnit] = [:]
    private var timeObserver: Any?
    private var extractedAudioURL: URL?
    private var saveWork: DispatchWorkItem?
    private var refreshPending = false
    private var suppressChangeHandling = false
    private var exportCancel: CancelFlag?
    private var lastDriftCheck = Date.distantPast
    private var outroTimer: Timer?
    private var outroClockStart = Date()
    private var audioTask: Task<Void, Never>?
    /// Last full-size source frame read for the scopes / wizard.
    var stillCache: (time: Double, image: CIImage)?

    var duration: Double { info?.duration ?? 0 }
    var hasVideo: Bool { info != nil }
    var frameRate: Double { info?.frameRate ?? 30 }
    var outputDuration: Double {
        EditMath.timeMap(duration: duration, trimStart: project.trimStart, trimEnd: project.trimEnd, cuts: project.cuts).outputDuration
    }
    var outroDuration: Double { project.outro?.duration ?? 0 }
    /// The timeline shows the recording, then the outro bumper after it.
    var timelineDuration: Double { duration + outroDuration }
    /// Where the playhead is on the timeline (in the outro: after the recording).
    var playheadTime: Double { outroTime.map { duration + $0 } ?? currentTime }

    init() {
        player.isMuted = false
        player.automaticallyWaitsToMinimizeStalling = false
        loadColorProfiles()
        refreshPresetNames()
        loadRecentProjects()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.saveNow()
                self?.audio.shutdown()
            }
        }
    }

    // MARK: - Opening

    /// Opens whatever was chosen or dropped: a project file, or a video (new project).
    func open(_ url: URL) async {
        if url.pathExtension.lowercased() == ProjectFile.fileExtension {
            await openProject(at: url)
        } else {
            await newProject(fromVideo: url)
        }
    }

    /// Starts a new project from a recording, then asks where to save it.
    func newProject(fromVideo url: URL) async {
        saveNow()
        let fresh = loadRecoveredProject(for: url) ?? newProject(for: url)
        guard await load(video: url, project: fresh, projectFile: nil) else { return }
        presentSaveAsPanel(suggestedName: url.deletingPathExtension().lastPathComponent)
    }

    /// Opens a saved project file and its recording.
    func openProject(at url: URL) async {
        let p: Project
        do {
            p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: url))
        } catch {
            alertMessage = "Could not open the project “\(url.deletingPathExtension().lastPathComponent)”: \(error.localizedDescription)"
            forgetRecent(url)
            return
        }
        saveNow()
        var video = URL(fileURLWithPath: p.sourcePath)
        if !FileManager.default.fileExists(atPath: video.path) {
            // The recording was moved or renamed: ask where it is now.
            guard let found = locateMissingVideo(named: video.lastPathComponent, project: url) else { return }
            video = found
        }
        guard await load(video: video, project: p, projectFile: url) else { return }
        noteRecent(url)
        if video.path != p.sourcePath { saveNow() }      // remember the new location
    }

    private func load(video url: URL, project given: Project, projectFile: URL?) async -> Bool {
        pause()
        saveNow()
        PluginWindows.shared.closeAll()
        pluginUnits.removeAll()
        audioTask?.cancel()
        audioReady = false
        audioStatus = nil
        thumbnails = []
        stillCache = nil
        pendingCutStart = nil
        stopOutroClock()
        outroTime = nil

        do {
            let info = try await SourceInfo.load(url: url)
            guard info.videoTrack != nil else {
                alertMessage = "That file doesn’t contain any video."
                return false
            }
            self.info = info
            sourceURL = url
            projectURL = projectFile        // set before the new edits arrive, so autosave goes to the right file

            var p = given
            p.sourcePath = url.path
            suppressChangeHandling = true
            project = p
            suppressChangeHandling = false
            pushRenderState()

            let item = AVPlayerItem(asset: info.asset)
            item.videoComposition = CompositionBuilder.previewComposition(for: info, renderer: renderer)
            player.replaceCurrentItem(with: item)
            player.isMuted = false   // until processed audio is ready
            installTimeObserver()
            seek(to: p.trimStart)

            await reconcilePlugins()
            audioTask = Task { await prepareAudio(info: info, url: url) }
            Task { await makeThumbnails(info: info) }
            return true
        } catch {
            alertMessage = "Could not open the video: \(error.localizedDescription)"
            return false
        }
    }

    private func newProject(for url: URL) -> Project {
        var p = Project()
        p.sourcePath = url.path
        if let preset = loadPreset(named: Self.defaultPresetName) {
            p.grade = preset.grade
            p.audio = preset.audio
        }
        p.outro = OutroLibrary.shared.defaultBumper
        return p
    }

    private func prepareAudio(info: SourceInfo, url: URL) async {
        guard info.audioTrack != nil else {
            audioStatus = "This video has no audio."
            return
        }
        let cacheURL = Self.cacheDirectory.appendingPathComponent(Self.key(for: url) + ".caf")
        let fm = FileManager.default
        let sourceDate = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
        let cacheDate = (try? fm.attributesOfItem(atPath: cacheURL.path)[.modificationDate] as? Date) ?? .distantPast
        if !fm.fileExists(atPath: cacheURL.path) || cacheDate < sourceDate {
            audioStatus = "Preparing audio… 0%"
            do {
                let partial = cacheURL.appendingPathExtension("partial")
                try await AudioExtractor.extract(from: info, to: partial) { p in
                    Task { @MainActor [weak self] in self?.audioStatus = "Preparing audio… \(Int(p * 100))%" }
                }
                try Task.checkCancellation()
                try? fm.removeItem(at: cacheURL)
                try fm.moveItem(at: partial, to: cacheURL)
            } catch is CancellationError {
                return
            } catch {
                audioStatus = "Audio could not be prepared: \(error.localizedDescription)"
                return
            }
        }
        guard sourceURL == url else { return }
        do {
            try audio.load(url: cacheURL, channelMode: project.effectiveAudio.channelMode)
            audio.apply(project.effectiveAudio)
            extractedAudioURL = cacheURL
            rebuildAudioGraph()
            audioReady = true
            audioStatus = nil
            player.isMuted = true      // sound now comes from the processing engine
            if isPlaying { startSynced() }
        } catch {
            audioStatus = "Audio engine error: \(error.localizedDescription)"
        }
    }

    private func makeThumbnails(info: SourceInfo) async {
        let gen = AVAssetImageGenerator(asset: info.asset)
        gen.maximumSize = CGSize(width: 240, height: 135)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
        let count = 16
        var images: [CGImage] = []
        for i in 0..<count {
            let t = info.duration * (Double(i) + 0.5) / Double(count)
            if let result = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)) {
                images.append(result.image)
            }
        }
        if self.info?.asset === info.asset { thumbnails = images }
    }

    // MARK: - Change handling

    private func projectDidChange(from old: Project) {
        guard !suppressChangeHandling else { return }
        if project.effectiveGrade != old.effectiveGrade || project.titles != old.titles {
            pushRenderState()
        }
        if project.effectiveAudio != old.effectiveAudio {
            let effective = project.effectiveAudio
            audio.apply(effective)
            // A change to the sound starts a fresh loudness measurement
            // (listening volume and the guide's target don't change the sound).
            var now = effective, before = old.effectiveAudio
            now.previewGain = 0; before.previewGain = 0
            now.loudnessGuide = .web; before.loudnessGuide = .web
            if now != before { audio.loudness.reset() }
            for slot in effective.plugins {
                pluginUnits[slot.id]?.auAudioUnit.shouldBypassEffect = slot.bypassed
            }
        }
        scheduleSave()
    }

    private func pushRenderState() {
        if let err = renderer.update(grade: project.effectiveGrade, titles: project.titles, bypassGrade: compareOriginal) {
            alertMessage = "The LUT could not be loaded: \(err)"
            project.grade.lutPath = nil
        }
        refreshFrame()
    }

    /// When paused, re-render the current frame so slider changes show instantly.
    private func refreshFrame() {
        guard !isPlaying, !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshPending = false
                guard let item = self.player.currentItem, let vc = item.videoComposition else { return }
                item.videoComposition = vc.mutableCopy() as? AVVideoComposition
            }
        }
    }

    // MARK: - Transport

    private func installTimeObserver() {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
    }

    private func tick(_ t: Double) {
        guard t.isFinite, outroTime == nil else { return }
        currentTime = t
        guard isPlaying else { return }
        if skipRemovedParts,
           let target = EditMath.skipTarget(for: t, duration: duration, trimStart: project.trimStart, trimEnd: project.trimEnd, cuts: project.cuts) {
            if target == .infinity {
                if project.outro != nil { startOutroPlayback(from: 0) } else { pause() }
            } else {
                seek(to: target)
            }
            return
        }
        if player.rate == 0 && player.currentItem?.status == .readyToPlay && t >= duration - 0.05 {
            if project.outro != nil && outroTime == nil { startOutroPlayback(from: 0) } else { pause() }
            return
        }
        if audioReady, Date().timeIntervalSince(lastDriftCheck) > 2 {
            lastDriftCheck = Date()
            if let at = audio.currentTime, abs(at - t) > 0.12 {
                let delay = 0.15
                let host = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: delay)
                audio.play(from: t + delay, atHostTime: host)
            }
        }
    }

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        guard hasVideo, !exportState.isRunning else { return }
        if let o = outroTime, project.outro != nil {
            if o < outroDuration - 0.05 {
                isPlaying = true
                startOutroPlayback(from: o)
                return
            }
            outroTime = nil                      // finished: play from the start again
            currentTime = project.trimStart
        }
        if let target = EditMath.skipTarget(for: currentTime, duration: duration, trimStart: project.trimStart, trimEnd: project.trimEnd, cuts: project.cuts), skipRemovedParts {
            currentTime = target == .infinity ? project.trimStart : target
        }
        isPlaying = true
        audio.loudness.reset()
        let start = currentTime
        player.seek(to: CMTime(seconds: start, preferredTimescale: 90_000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.startSynced()
            }
        }
    }

    /// Starts video and processed audio at the same future instant.
    private func startSynced() {
        let delay = 0.12
        let host = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: delay)
        let t = player.currentTime().seconds
        player.setRate(1, time: .invalid, atHostTime: CMClockMakeHostTimeFromSystemUnits(host))
        if audioReady { audio.play(from: t, atHostTime: host) }
        lastDriftCheck = Date()
    }

    func pause() {
        isPlaying = false
        stopOutroClock()
        player.pause()
        audio.stop()
        refreshFrame()
    }

    func seek(to t: Double, exact: Bool = true) {
        if outroTime != nil {
            stopOutroClock()
            outroTime = nil
        }
        let target = min(max(0, t), duration)
        currentTime = target
        let tol = exact ? CMTime.zero : CMTime(seconds: 0.25, preferredTimescale: 600)
        if isPlaying { audio.stop() }
        player.seek(to: CMTime(seconds: target, preferredTimescale: 90_000), toleranceBefore: tol, toleranceAfter: tol) { [weak self] finished in
            Task { @MainActor in
                guard let self, finished, self.isPlaying else { return }
                self.startSynced()
            }
        }
    }

    /// Moves the playhead from the timeline: past the end of the recording is the outro.
    func scrub(to t: Double, exact: Bool) {
        if project.outro != nil, t > duration {
            if isPlaying { pause() }
            player.pause()
            audio.stop()
            outroTime = min(t - duration, outroDuration)
        } else {
            seek(to: t, exact: exact)
        }
    }

    // MARK: - Outro bumper

    /// Plays the outro bumper (the preview draws it over the picture).
    private func startOutroPlayback(from offset: Double) {
        player.pause()
        audio.stop()
        stopOutroClock()
        isPlaying = true
        outroTime = offset
        outroClockStart = Date().addingTimeInterval(-offset)
        outroTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                let t = Date().timeIntervalSince(self.outroClockStart)
                if t >= self.outroDuration {
                    self.outroTime = self.outroDuration
                    self.pause()
                } else {
                    self.outroTime = t
                }
            }
        }
    }

    private func stopOutroClock() {
        outroTimer?.invalidate()
        outroTimer = nil
    }

    /// Plays just the outro, from its start.
    func previewOutro() {
        guard project.outro != nil, hasVideo else { return }
        startOutroPlayback(from: 0)
    }

    /// Adds a saved outro to the end of this sermon.
    func useOutro(_ b: OutroBumper) {
        guard hasVideo else { return }
        project.outro = b
    }

    /// Saves an image as a new outro and adds it to the end of this sermon.
    func addOutro(imageAt url: URL) {
        do {
            let b = try OutroLibrary.shared.add(imageAt: url)
            useOutro(b)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func removeOutro() {
        if outroTime != nil { pause(); outroTime = nil }
        project.outro = nil
    }

    /// Handles a drop on the timeline: a saved outro (by id) or an image file.
    func handleOutroDrop(_ text: String) -> Bool {
        let prefix = "sermonedit-outro:"
        guard text.hasPrefix(prefix), let id = UUID(uuidString: String(text.dropFirst(prefix.count))),
              let b = OutroLibrary.shared.item(id) else { return false }
        useOutro(b)
        return true
    }

    func step(seconds: Double) { seek(to: currentTime + seconds) }
    func stepFrames(_ n: Int) {
        if isPlaying { pause() }
        seek(to: currentTime + Double(n) / max(frameRate, 1))
    }

    // MARK: - Trim / cuts

    func setTrimStart() {
        let end = project.trimEnd ?? duration
        project.trimStart = min(currentTime, max(0, end - 1))
    }

    func setTrimEnd() {
        project.trimEnd = max(currentTime, project.trimStart + 1)
    }

    func resetTrim() {
        project.trimStart = 0
        project.trimEnd = nil
    }

    func markCut() {
        if let start = pendingCutStart {
            let span = TimeSpan(start: min(start, currentTime), end: max(start, currentTime))
            pendingCutStart = nil
            guard span.duration > 0.05 else { return }
            project.cuts.append(span)
            project.cuts.sort { $0.start < $1.start }
        } else {
            pendingCutStart = currentTime
        }
    }

    func cancelPendingCut() { pendingCutStart = nil }

    func removeCut(_ id: UUID) { project.cuts.removeAll { $0.id == id } }

    // MARK: - Titles

    func addTitle(style: TitleStyle) {
        var t = TitleOverlay()
        t.style = style
        t.start = currentTime
        if style == .centered { t.title = "Sermon Title"; t.subtitle = "Scripture reference" }
        project.titles.append(t)
        project.titles.sort { $0.start < $1.start }
    }

    func removeTitle(_ id: UUID) { project.titles.removeAll { $0.id == id } }

    // MARK: - Picture helpers

    func resetGrade() {
        let lut = project.grade.lutPath
        project.grade = VideoGrade()
        project.grade.lutPath = lut
    }

    /// Sets exposure so the centre of the frame (where the speaker usually is)
    /// lands at a natural brightness.
    func autoLight() async {
        guard let info else { return }
        let gen = AVAssetImageGenerator(asset: info.asset)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        do {
            let result = try await gen.image(at: CMTime(seconds: currentTime, preferredTimescale: 600))
            let img = CIImage(cgImage: result.image)
            let e = img.extent
            let center = CGRect(x: e.minX + e.width * 0.25, y: e.minY + e.height * 0.2, width: e.width * 0.5, height: e.height * 0.6)
            let avg = img.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: center)])
            var px = [Float](repeating: 0, count: 4)
            FrameRenderer.context.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                         format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB))
            let y = Double(0.2126 * px[0] + 0.7152 * px[1] + 0.0722 * px[2])
            let ev = min(max(log2(0.16 / max(y, 0.001)), -1.5), 2)
            project.grade.exposure = (ev * 10).rounded() / 10
        } catch {
            alertMessage = "Auto light failed: \(error.localizedDescription)"
        }
    }

    // MARK: - White balance

    func beginColorPick(_ target: WhiteBalanceMath.Target) {
        pause()
        compareOriginal = false
        colorPick = target
    }

    func cancelColorPick() { colorPick = nil }

    func resetWhiteBalance() { project.grade.whiteBalance = WhiteBalance() }

    /// `point` is in 0...1 picture coordinates with the origin at the top-left.
    func pickColor(at point: CGPoint) async {
        guard let target = colorPick, hasVideo else { return }
        colorPick = nil
        lastPickPoint = point
        do {
            let img = try await sourceStill(at: currentTime)
            guard let px = measureLinear(img, at: point) else { return }
            switch WhiteBalanceMath.balance(for: px, target: target) {
            case .success(let wb):
                project.grade.whiteBalance = wb
            case .failure(.tooDark):
                alertMessage = "That spot is too dark to measure. Click a well-lit part of the face (forehead or cheek)" +
                    (target == .neutral ? ", or a brighter white or grey area." : ".")
            case .failure(.clipped):
                alertMessage = "That spot is overexposed (pure white), so its colour can't be measured. Try a spot with a little detail, or lower the camera exposure next time."
            }
        } catch {
            alertMessage = "Couldn't read the picture: \(error.localizedDescription)"
        }
        try? await Task.sleep(for: .seconds(1.6))
        if lastPickPoint == point { lastPickPoint = nil }
    }

    // MARK: - Plugins

    func refreshAvailablePlugins() {
        availablePlugins = PluginHost.availableEffects()
    }

    func addPlugin(_ p: AvailablePlugin) async {
        do {
            let unit = try await PluginHost.instantiate(p.desc, name: p.name, state: nil, sampleRate: audio.sampleRate)
            let slot = PluginSlot(name: p.name, manufacturer: p.manufacturerName,
                                  componentType: p.desc.componentType, componentSubType: p.desc.componentSubType,
                                  componentManufacturer: p.desc.componentManufacturer)
            pluginUnits[slot.id] = unit
            project.audio.plugins.append(slot)
            rebuildAudioGraph()
            PluginWindows.shared.show(slotID: slot.id, title: p.name, unit: unit)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func removePlugin(_ id: UUID) {
        PluginWindows.shared.close(slotID: id)
        project.audio.plugins.removeAll { $0.id == id }
        rebuildAudioGraph()
        pluginUnits[id] = nil
    }

    func movePlugin(_ id: UUID, by delta: Int) {
        guard let i = project.audio.plugins.firstIndex(where: { $0.id == id }) else { return }
        let j = i + delta
        guard j >= 0, j < project.audio.plugins.count else { return }
        project.audio.plugins.swapAt(i, j)
        rebuildAudioGraph()
    }

    func showPluginUI(_ id: UUID) {
        guard let unit = pluginUnits[id], let slot = project.audio.plugins.first(where: { $0.id == id }) else { return }
        PluginWindows.shared.show(slotID: id, title: slot.name, unit: unit)
    }

    func isPluginLoaded(_ id: UUID) -> Bool { pluginUnits[id] != nil }

    /// Makes the live plugin instances match project.audio.plugins.
    private func reconcilePlugins() async {
        let wanted = Set(project.audio.plugins.map(\.id))
        for id in pluginUnits.keys where !wanted.contains(id) {
            PluginWindows.shared.close(slotID: id)
            pluginUnits[id] = nil
        }
        var failures: [String] = []
        for slot in project.effectiveAudio.plugins where pluginUnits[slot.id] == nil {
            do {
                let unit = try await PluginHost.instantiate(PluginHost.description(for: slot), name: slot.name,
                                                            state: slot.state, sampleRate: audio.sampleRate)
                unit.auAudioUnit.shouldBypassEffect = slot.bypassed
                pluginUnits[slot.id] = unit
            } catch {
                failures.append(slot.name)
            }
        }
        rebuildAudioGraph()
        if !failures.isEmpty {
            alertMessage = "These plugins could not be loaded (are they installed and licensed in Waves Central?): \(failures.joined(separator: ", ")). They will be skipped."
        }
    }

    private func rebuildAudioGraph() {
        let units = project.audio.plugins.compactMap { pluginUnits[$0.id] }
        do {
            try audio.rebuildGraph(plugins: units)
            audio.apply(project.effectiveAudio)
        } catch {
            alertMessage = "Audio engine error: \(error.localizedDescription)"
        }
    }

    private func capturePluginStates() {
        suppressChangeHandling = true
        for i in project.audio.plugins.indices {
            if let unit = pluginUnits[project.audio.plugins[i].id], let data = PluginHost.captureState(unit) {
                project.audio.plugins[i].state = data
            }
        }
        suppressChangeHandling = false
    }

    // MARK: - Export

    var canExport: Bool { hasVideo && !exportState.isRunning && (audioReady || info?.audioTrack == nil) }

    func startExport(videoURL: URL?, audioOnlyURL: URL?) {
        guard let info, videoURL != nil || audioOnlyURL != nil else { return }
        pause()
        capturePluginStates()
        saveNow()
        // Export exactly what is seen and heard: switched-off sections are left out.
        var project = self.project
        project.grade = project.effectiveGrade
        project.audio = project.effectiveAudio
        let renderer = self.renderer.snapshot()
        let extracted = extractedAudioURL
        let sampleRate = audio.sampleRate
        let cancel = CancelFlag()
        exportCancel = cancel
        var steps: [ExportStep] = []
        if extracted != nil {
            steps.append(ExportStep(title: "Processing the audio", phases: ["Processing audio"], weight: 0.12))
            steps.append(ExportStep(title: "Setting the loudness", phases: ["Setting loudness"], weight: 0.04))
        }
        if videoURL != nil {
            steps.append(ExportStep(title: "Rendering the video", phases: ["Rendering video", "Finishing"], weight: 0.8, isVideo: true))
        }
        if let a = audioOnlyURL {
            steps.append(ExportStep(title: a.pathExtension.lowercased() == "mp3" ? "Saving the MP3" : "Saving the audio file",
                                    phases: ["Saving MP3", "Saving audio file"], weight: 0.04))
        }
        var start = ExportState(isRunning: true, phase: "Starting", progress: 0)
        start.steps = steps
        start.startedAt = Date()
        start.stepStartedAt = Date()
        start.videoSeconds = outputDuration + (videoURL != nil ? outroDuration : 0)
        exportState = start
        updateDockProgress()

        Task {
            do {
                var units: [AVAudioUnit] = []
                for slot in project.audio.plugins where !slot.bypassed {
                    units.append(try await PluginHost.instantiate(PluginHost.description(for: slot), name: slot.name,
                                                                  state: slot.state, sampleRate: sampleRate))
                }
                let job = ExportJob(info: info, project: project, extractedAudioURL: extracted, renderer: renderer,
                                    plugins: units, videoURL: videoURL, audioOnlyURL: audioOnlyURL)
                let report: Exporter.Report = { phase, progress in
                    Task { @MainActor [weak self] in
                        guard let self, self.exportState.isRunning else { return }
                        if self.exportState.phase != phase || abs(self.exportState.progress - progress) > 0.002 || progress >= 1 {
                            self.exportState.update(phase: phase, progress: progress)
                            self.updateDockProgress()
                        }
                    }
                }
                let preview: Exporter.Preview = { frame, time in
                    Task { @MainActor [weak self] in
                        guard let self, self.exportState.isRunning else { return }
                        self.exportState.preview = frame
                        self.exportState.previewTime = time
                    }
                }
                try await Task.detached(priority: .userInitiated) {
                    try await Exporter.run(job, cancel: cancel, report: report, preview: preview)
                }.value
                finishExport(message: "Export finished in \(EditMath.formatTime(exportState.elapsed())).",
                             files: [videoURL, audioOnlyURL].compactMap { $0 })
            } catch is CancellationError {
                finishExport(message: "Export cancelled.", files: [])
            } catch {
                finishExport(message: "Export failed: \(error.localizedDescription)", files: [])
            }
        }
    }

    func cancelExport() { exportCancel?.cancel() }

    private func finishExport(message: String, files: [URL]) {
        var done = exportState
        done.isRunning = false
        done.message = message
        done.finishedFiles = files
        done.finishedAt = Date()
        if !files.isEmpty { done.currentStep = done.steps.count; done.progress = 1 }
        exportState = done
        updateDockProgress()
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }

    /// Shows the export's progress on the Dock icon, so it can be followed from other apps.
    private func updateDockProgress() {
        NSApp.dockTile.badgeLabel = exportState.isRunning ? "\(Int(exportState.overall * 100))%" : nil
    }

    // MARK: - Presets ("looks")

    static let defaultPresetName = "Default for new sermons"

    func savePreset(named name: String) {
        capturePluginStates()
        let preset = StylePreset(name: name, grade: project.grade, audio: project.audio)
        do {
            let data = try JSONEncoder.pretty.encode(preset)
            try data.write(to: Self.presetDirectory.appendingPathComponent(Self.fileSafe(name) + ".json"))
            refreshPresetNames()
        } catch {
            alertMessage = "Could not save preset: \(error.localizedDescription)"
        }
    }

    func applyPreset(named name: String, picture: Bool = true, sound: Bool = true) async {
        guard let preset = loadPreset(named: name) else { return }
        if picture { project.grade = preset.grade }
        if sound {
            for slot in project.audio.plugins { PluginWindows.shared.close(slotID: slot.id) }
            pluginUnits.removeAll()
            project.audio = preset.audio
            // Fresh IDs so plugin instances don't collide with the preset file.
            for i in project.audio.plugins.indices { project.audio.plugins[i].id = UUID() }
            await reconcilePlugins()
        }
    }

    func deletePreset(named name: String) {
        try? FileManager.default.removeItem(at: Self.presetDirectory.appendingPathComponent(Self.fileSafe(name) + ".json"))
        refreshPresetNames()
    }

    private func loadPreset(named name: String) -> StylePreset? {
        let url = Self.presetDirectory.appendingPathComponent(Self.fileSafe(name) + ".json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(StylePreset.self, from: data)
    }

    private func refreshPresetNames() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.presetDirectory, includingPropertiesForKeys: nil)) ?? []
        presetNames = files.filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(StylePreset.self, from: $0) }?.name }
            .sorted()
    }

    // MARK: - Saving

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// Writes the project: to its project file, or (not saved as a project
    /// yet) to a recovery copy, so nothing is ever lost.
    func saveNow() {
        guard let url = sourceURL else { return }
        capturePluginStates()
        do {
            let data = try JSONEncoder.pretty.encode(project)
            if let projectURL {
                try data.write(to: projectURL, options: .atomic)
            } else {
                try data.write(to: Self.projectDirectory.appendingPathComponent(Self.key(for: url) + ".json"), options: .atomic)
            }
        } catch {
            alertMessage = "Could not save the project: \(error.localizedDescription)"
        }
    }

    /// File ▸ Save: saves to the project file, asking where the first time.
    func save() {
        guard hasVideo else { return }
        if projectURL == nil {
            presentSaveAsPanel(suggestedName: sourceURL?.deletingPathExtension().lastPathComponent ?? "Sermon")
        } else {
            saveNow()
        }
    }

    /// File ▸ Save As…: saves a copy under a new name and keeps working on it.
    func saveAs() {
        guard hasVideo else { return }
        let name = projectURL?.deletingPathExtension().lastPathComponent
            ?? sourceURL?.deletingPathExtension().lastPathComponent ?? "Sermon"
        presentSaveAsPanel(suggestedName: name)
    }

    private func presentSaveAsPanel(suggestedName: String) {
        let panel = NSSavePanel()
        panel.title = "Save Project"
        panel.message = "Save this sermon’s edits as a project, so you can open it again any time."
        panel.allowedContentTypes = [.sermonEditProject]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = suggestedName + "." + ProjectFile.fileExtension
        panel.directoryURL = projectURL?.deletingLastPathComponent() ?? ProjectFile.defaultFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        projectURL = url
        saveNow()
        noteRecent(url)
    }

    private func locateMissingVideo(named name: String, project: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Find the Recording"
        panel.message = "“\(project.deletingPathExtension().lastPathComponent)” uses “\(name)”, which has been moved or renamed. Please find it."
        panel.allowedContentTypes = [.movie, .audiovisualContent]
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Edits made before projects existed (or never saved as one) for this recording.
    private func loadRecoveredProject(for url: URL) -> Project? {
        let file = Self.projectDirectory.appendingPathComponent(Self.key(for: url) + ".json")
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Project.self, from: data)
    }

    // MARK: Recent projects

    private static let recentKey = "recentProjects"

    private func loadRecentProjects() {
        let paths = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
        recentProjects = paths.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func noteRecent(_ url: URL) {
        var list = recentProjects.filter { $0.standardizedFileURL != url.standardizedFileURL }
        list.insert(url, at: 0)
        recentProjects = Array(list.prefix(10))
        UserDefaults.standard.set(recentProjects.map(\.path), forKey: Self.recentKey)
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    private func forgetRecent(_ url: URL) {
        recentProjects.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        UserDefaults.standard.set(recentProjects.map(\.path), forKey: Self.recentKey)
    }

    func clearRecentProjects() {
        recentProjects = []
        UserDefaults.standard.removeObject(forKey: Self.recentKey)
    }

    /// Window title: the project name, or the recording's name until it is saved.
    var windowTitle: String {
        if let projectURL { return projectURL.deletingPathExtension().lastPathComponent }
        if let sourceURL { return sourceURL.deletingPathExtension().lastPathComponent + " — not saved as a project" }
        return "SermonEdit"
    }

    // MARK: - Storage locations

    static func appDirectory(_ base: FileManager.SearchPathDirectory, _ sub: String) -> URL {
        let root = FileManager.default.urls(for: base, in: .userDomainMask)[0]
            .appendingPathComponent("SermonEdit", isDirectory: true)
            .appendingPathComponent(sub, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static var projectDirectory: URL { appDirectory(.applicationSupportDirectory, "Projects") }
    static var presetDirectory: URL { appDirectory(.applicationSupportDirectory, "Presets") }
    static var cacheDirectory: URL { appDirectory(.cachesDirectory, "Audio") }

    /// Stable (across launches) key for a file path.
    static func key(for url: URL) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in url.standardizedFileURL.path.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    private static func fileSafe(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        return String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}
