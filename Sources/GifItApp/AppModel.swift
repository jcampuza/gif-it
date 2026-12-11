import AppKit
import Combine
import GifItCore
import GifItMac

@MainActor
final class AppModel: ObservableObject {
  @Published private(set) var phase: CapturePhase = .idle
  @Published private(set) var statusMessage = "Ready to capture a window or screen"
  @Published private(set) var settings: CaptureSettings
  @Published private(set) var screenRecordingGranted = ScreenRecordingPermission.isGranted
  @Published private(set) var editingShortcut: CaptureMode?

  private let persistence: SettingsPersistence
  private let picker: WindowPickerCoordinator
  private let frontmostWindow: FrontmostWindowLocator
  private let recorder: any RecordingControlling
  private let exporter: any MediaExporting
  private let delivery: any ArtifactDelivering
  private let artifacts: any ArtifactStoring
  private let hotKey: GlobalShortcutRegistrar
  private let recordingPanel: RecordingPanelController
  private let preview = RecordingPreviewController()
  private var captureScreen: NSScreen?
  private let fileManager: FileManager

  private var machine = CaptureStateMachine()
  private var activeSettings: CaptureSettings?
  private var recordingStartedAt: Date?
  private var currentWorkingURL: URL?
  private var workflowID: UInt64 = 0
  private var startTask: Task<Void, Never>?
  private var resolveTask: Task<Void, Never>?
  private var isPickerDrivenCapture = false
  private var finalizationTask: Task<Void, Never>?
  private var autoStopTask: Task<Void, Never>?
  private var shortcutMonitor: Any?
  private var activationObserver: NSObjectProtocol?
  private var isTerminating = false
  @Published private(set) var lastArtifact: URL?

  init(
    persistence: SettingsPersistence = SettingsPersistence(),
    picker: WindowPickerCoordinator = WindowPickerCoordinator(),
    frontmostWindow: FrontmostWindowLocator = FrontmostWindowLocator(),
    recorder: any RecordingControlling = ScreenCaptureRecorder(),
    exporter: any MediaExporting = MediaExporter(),
    delivery: any ArtifactDelivering = ArtifactDelivery(),
    artifacts: any ArtifactStoring = ArtifactStore(),
    hotKey: GlobalShortcutRegistrar = GlobalShortcutRegistrar(),
    recordingPanel: RecordingPanelController = RecordingPanelController(),
    fileManager: FileManager = .default
  ) {
    self.persistence = persistence
    self.picker = picker
    self.frontmostWindow = frontmostWindow
    self.recorder = recorder
    self.exporter = exporter
    self.delivery = delivery
    self.artifacts = artifacts
    self.hotKey = hotKey
    self.recordingPanel = recordingPanel
    self.fileManager = fileManager
    settings = persistence.load()

    picker.onSelection = { [weak self] filter in
      guard let self, self.isPickerDrivenCapture else { return }
      self.launchRecording(CaptureTarget(window: filter))
    }
    picker.onCancellation = { [weak self] _ in
      guard let self, self.isPickerDrivenCapture else { return }
      switch self.phase {
      case .starting:
        Task { @MainActor in await self.cancelStartup() }
      case .recording:
        Task { @MainActor in await self.stopRecording() }
      case .picking:
        self.isPickerDrivenCapture = false
        self.picker.deactivate()
        self.transition(.pickerCancelled)
        self.statusMessage = "Capture cancelled"
      default:
        break
      }
    }
    picker.onFailure = { [weak self] error in
      guard let self, self.isPickerDrivenCapture else { return }
      Task { @MainActor in await self.failWorkflow(error) }
    }
    recorder.onUnexpectedFinish = { [weak self] result in
      Task { @MainActor in self?.unexpectedFinish(result) }
    }
    activationObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.screenRecordingGranted = ScreenRecordingPermission.isGranted
      }
    }

    hotKey.onPress = { [weak self] mode in self?.handleHotKey(mode) }
    for mode in CaptureMode.allCases {
      do {
        try hotKey.register(settings[shortcutFor: mode], for: mode)
      } catch {
        statusMessage =
          "\(settings[shortcutFor: mode].displayName) is unavailable. Choose another shortcut."
      }
    }
    Task { [weak self, artifacts] in
      try? await artifacts.prune()
      let recent = try? await artifacts.latestRecording()
      guard let self, self.workflowID == 0, self.lastArtifact == nil else { return }
      self.lastArtifact = recent
    }
  }

  var menuBarSymbol: String {
    switch phase {
    case .recording: "record.circle.fill"
    case .starting, .converting, .delivering, .finalizing: "hourglass"
    case .failed: "exclamationmark.triangle"
    default: "viewfinder.rectangular"
    }
  }

  var canCapture: Bool {
    switch phase {
    case .idle, .failed: !isTerminating && editingShortcut == nil
    default: false
    }
  }

  var canStop: Bool { phase.isRecording && !isTerminating }
  var hasLastArtifact: Bool { lastArtifact.map(isPlausibleArtifact) == true }

  private func handleHotKey(_ mode: CaptureMode) {
    // Carbon can intercept an existing binding before the local key monitor sees it.
    if editingShortcut != nil {
      handleExistingShortcut(mode)
      return
    }
    switch phase {
    case .idle, .failed:
      requestCapture(mode)
    case .recording:
      Task { await stopRecording() }
    default:
      NSSound.beep()
    }
  }

  func requestCapture(_ mode: CaptureMode) {
    let screen = mode == .currentScreen ? CaptureTarget.screenUnderPointer() : nil
    guard beginSelection() else { return }
    statusMessage = "Starting recording…"
    let id = workflowID
    resolveTask = Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.resolveTask = nil }
      do {
        let target: CaptureTarget
        switch mode {
        case .frontmostWindow:
          target = CaptureTarget(window: try await self.frontmostWindow.locate())
        case .currentScreen:
          target = try await CaptureTarget(screen: screen)
        }
        guard self.phase == .picking, id == self.workflowID, !self.isTerminating else { return }
        self.launchRecording(target)
      } catch {
        guard self.phase == .picking, id == self.workflowID, !self.isTerminating else { return }
        if mode == .frontmostWindow {
          self.presentPicker()
        } else {
          await self.failWorkflow(error)
        }
      }
    }
  }

  func requestCaptureWithPicker() {
    guard beginSelection() else { return }
    presentPicker()
  }

  private func beginSelection() -> Bool {
    guard canCapture, ensureScreenRecordingAccess() else { return false }
    preview.dismiss()
    isPickerDrivenCapture = false
    transition(.requestPicker)
    return true
  }

  private func ensureScreenRecordingAccess() -> Bool {
    screenRecordingGranted = ScreenRecordingPermission.isGranted
    if !screenRecordingGranted {
      screenRecordingGranted = ScreenRecordingPermission.request()
      guard screenRecordingGranted else {
        transition(.failed("Screen Recording permission is required"))
        statusMessage = "Allow Gif It in Privacy & Security > Screen Recording"
        return false
      }
    }
    return true
  }

  private func presentPicker() {
    isPickerDrivenCapture = true
    statusMessage = "Choose a window"
    picker.present()
  }

  func stopRecording() async {
    if let finalizationTask {
      await finalizationTask.value
      return
    }
    guard phase.isRecording else { return }
    stopCaptureUI()
    transition(.stopRequested)
    statusMessage = "Finishing recording…"
    let id = workflowID
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      await self.stopAndFinalize(workflowID: id)
    }
    finalizationTask = task
    await task.value
  }

  func setFormat(_ format: CaptureFormat) {
    settings.format = format
    persistSettings()
  }

  func setGIFQuality(_ quality: GIFQuality) {
    settings.gifQuality = quality
    persistSettings()
  }

  func setDestination(_ destination: DestinationKind) {
    settings.destination = destination
    persistSettings()
  }

  func setIncludesCursor(_ includesCursor: Bool) {
    settings.includesCursor = includesCursor
    persistSettings()
  }

  func setShowsMouseClicks(_ showsMouseClicks: Bool) {
    settings.showsMouseClicks = showsMouseClicks
    persistSettings()
  }

  func chooseFolder() {
    let panel = NSOpenPanel()
    panel.title = "Choose Capture Destination"
    panel.prompt = "Choose"
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    if panel.runModal() == .OK, let url = panel.url {
      settings.folderPath = url.path
      settings.destination = .folder
      persistSettings()
    }
  }

  func revealDestinationFolder() {
    guard let path = settings.folderPath else { return }
    NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
  }

  func beginShortcutRecording(for mode: CaptureMode) {
    guard canCapture else { return }
    editingShortcut = mode
    statusMessage = "Press a shortcut, or Escape to cancel"
    shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
      [weak self] event in
      Task { @MainActor in self?.handleShortcutEvent(event) }
      return nil
    }
    NSApp.activate(ignoringOtherApps: true)
  }

  func requestScreenRecordingAccess() {
    screenRecordingGranted = ScreenRecordingPermission.isGranted
    if !screenRecordingGranted {
      _ = ScreenRecordingPermission.request()
      screenRecordingGranted = ScreenRecordingPermission.isGranted
    }

    statusMessage =
      screenRecordingGranted
      ? "Screen Recording is allowed"
      : "Enable Gif It in Screen Recording, then relaunch"
    ScreenRecordingPermission.openSystemSettings()
  }

  func previewLastRecording() {
    guard let artifact = lastArtifact, isPlausibleArtifact(artifact) else {
      statusMessage = "No recording available to preview"
      return
    }
    preview.showPreview(for: artifact)
  }

  func saveLastRecordingAs() {
    guard let source = lastArtifact, isPlausibleArtifact(source) else { return }
    let panel = NSSavePanel()
    panel.title = "Save Last Recording"
    panel.nameFieldStringValue = source.lastPathComponent
    if panel.runModal() == .OK, let destination = panel.url {
      do {
        try TransactionalFileReplacement.copy(source: source, replacing: destination)
        statusMessage = "Saved \(destination.lastPathComponent)"
      } catch {
        statusMessage = error.localizedDescription
      }
    }
  }

  /// Puts the most recent recording back on the clipboard after something else replaced it.
  func recopyLastRecording() {
    guard let artifact = lastArtifact, isPlausibleArtifact(artifact) else {
      statusMessage = "No recording available to copy"
      return
    }
    let format = CaptureFormat(rawValue: artifact.pathExtension.lowercased()) ?? settings.format
    do {
      try delivery.copyToClipboard(artifact: artifact, format: format)
      statusMessage = "Copied \(artifact.lastPathComponent)"
    } catch {
      statusMessage = error.localizedDescription
    }
  }

  /// Stops accepting UI work and gives an in-flight recording its normal finalization path.
  func prepareForTermination() async {
    guard !isTerminating else {
      if let finalizationTask { await finalizationTask.value }
      return
    }
    isTerminating = true
    finishShortcutRecording()
    preview.dismiss()
    picker.deactivate()
    recordingPanel.hide()
    autoStopTask?.cancel()
    autoStopTask = nil
    resolveTask?.cancel()
    resolveTask = nil

    switch TerminationAction(phase: phase) {
    case .cancelStartupAndRecover:
      await cancelStartup(preserveRecovery: true)
    case .finalizeRecording:
      // `canStop` becomes false while terminating, but the workflow method deliberately
      // remains available so termination can preserve a complete recording.
      await stopRecording()
    case .awaitFinalization:
      if let finalizationTask { await finalizationTask.value }
    case .dismissPicker:
      transition(.pickerCancelled)
    case .teardown:
      break
    }
    await recorder.cancel()
    preserveOrRemoveWorkingArtifact()
  }

  /// Called by the application delegate after its grace period expires.
  func forceTerminationCleanup() async {
    isTerminating = true
    startTask?.cancel()
    finalizationTask?.cancel()
    autoStopTask?.cancel()
    resolveTask?.cancel()
    finishShortcutRecording()
    preview.dismiss()
    picker.deactivate()
    recordingPanel.hide()
    await recorder.cancel()
    preserveOrRemoveWorkingArtifact()
  }

  private func launchRecording(_ target: CaptureTarget) {
    guard phase == .picking, !isTerminating else { return }
    workflowID &+= 1
    let id = workflowID
    let snapshot = settings
    captureScreen = target.panelScreen ?? CaptureTarget.screenUnderPointer()
    activeSettings = snapshot
    recordingStartedAt = nil
    transition(.pickerSelected)
    statusMessage = "Starting recording…"
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      await self.startRecording(target: target, settings: snapshot, workflowID: id)
    }
    startTask = task
  }

  private func startRecording(
    target: CaptureTarget,
    settings snapshot: CaptureSettings,
    workflowID id: UInt64
  ) async {
    do {
      let workingURL = try await artifacts.makeWorkingURL()
      guard ownsStartingWorkflow(id) else {
        await artifacts.remove(workingURL)
        return
      }
      currentWorkingURL = workingURL
      try await recorder.start(
        filter: target.filter,
        outputURL: workingURL,
        options: RecordingOptions(
          includesCursor: snapshot.includesCursor,
          showsMouseClicks: snapshot.showsMouseClicks
        ),
        configureStream: { [picker, isPickerDrivenCapture] stream in
          guard isPickerDrivenCapture else { return }
          picker.configure(stream: stream)
        }
      )
      guard ownsStartingWorkflow(id) else {
        await recorder.cancel()
        return
      }

      let startedAt = Date()
      recordingStartedAt = startedAt
      transition(.recordingStarted)
      statusMessage = "Recording • 0:00 / 0:30"
      if target.showsPanel {
        recordingPanel.show(startedAt: startedAt, on: target.panelScreen) { [weak self] in
          Task { @MainActor in await self?.stopRecording() }
        }
      }
      autoStopTask = Task { [weak self] in
        try? await Task.sleep(for: .seconds(30))
        guard !Task.isCancelled else { return }
        await self?.stopRecording()
      }
    } catch {
      guard ownsStartingWorkflow(id) else {
        await recorder.cancel()
        return
      }
      await failWorkflow(error)
    }
    if workflowID == id { startTask = nil }
  }

  private func cancelStartup(preserveRecovery: Bool = false) async {
    guard phase == .starting else { return }
    workflowID &+= 1
    startTask?.cancel()
    startTask = nil
    stopCaptureUI()
    await recorder.cancel()
    if preserveRecovery {
      preserveOrRemoveWorkingArtifact()
    } else {
      await removeCurrentWorkingArtifact()
    }
    clearActiveWorkflow()
    transition(.pickerCancelled)
    statusMessage = "Capture cancelled"
  }

  private func stopAndFinalize(workflowID id: UInt64) async {
    defer { finalizationTask = nil }
    do {
      let source = try await recorder.stop()
      guard id == workflowID else {
        await artifacts.remove(source)
        return
      }
      try await finalize(source: source, settings: activeSettings ?? settings)
    } catch {
      guard id == workflowID else { return }
      await failWorkflow(error)
    }
  }

  private func unexpectedFinish(_ result: Result<URL, Error>) {
    guard phase.isStartingOrRecording, finalizationTask == nil else { return }
    stopCaptureUI()
    transition(.stopRequested)
    let id = workflowID
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.finalizationTask = nil }
      switch result {
      case .success(let source):
        do {
          try await self.finalize(source: source, settings: self.activeSettings ?? self.settings)
        } catch {
          await self.failWorkflow(error)
        }
      case .failure(let error):
        await self.failWorkflow(error)
      }
      if id != self.workflowID { return }
    }
    finalizationTask = task
  }

  private func finalize(source: URL, settings: CaptureSettings) async throws {
    let elapsed = Date().timeIntervalSince(recordingStartedAt ?? Date())
    guard elapsed >= 0.5 else {
      await artifacts.remove(source)
      if currentWorkingURL == source { currentWorkingURL = nil }
      clearActiveWorkflow()
      transition(.reset)
      statusMessage = "Recording too short"
      return
    }
    statusMessage = "Finishing recording…"
    do {
      try await exportAndDeliver(source: source, settings: settings)
    } catch {
      await failWorkflow(error, recoveryCandidate: source)
    }
  }

  private func exportAndDeliver(source: URL, settings: CaptureSettings) async throws {
    transition(.recordingFinalized)
    let artifact: URL
    switch settings.format {
    case .mp4:
      statusMessage = "Preparing MP4…"
      artifact = try await artifacts.promoteMP4(source)
      if currentWorkingURL == source { currentWorkingURL = nil }
    case .gif:
      statusMessage = "Converting GIF… 0%"
      let destination = try await artifacts.makeFinalURL(for: .gif)
      do {
        artifact = try await exporter.makeGIF(
          from: source,
          to: destination,
          quality: settings.gifQuality
        ) {
          [weak self] progress in
          Task { @MainActor in
            guard let self else { return }
            if case .failed = self.phase { return }
            self.transition(.conversionProgress(progress))
            self.statusMessage = "Converting GIF… \(Int(progress * 100))%"
          }
        }
        await artifacts.remove(source)
        if currentWorkingURL == source { currentWorkingURL = nil }
      } catch {
        await artifacts.remove(destination)
        throw error
      }
    }

    lastArtifact = artifact
    transition(.conversionFinished)
    statusMessage = settings.destination == .clipboard ? "Copying…" : "Saving…"
    let deliveredURL = try delivery.deliver(
      artifact: artifact,
      format: settings.format,
      settings: settings
    )
    transition(.deliveryFinished)
    statusMessage =
      settings.destination == .clipboard
      ? "Copied \(artifact.lastPathComponent)"
      : "Saved \(deliveredURL.lastPathComponent)"
    if !isTerminating {
      preview.showThumbnail(for: artifact, on: captureScreen)
    }
    clearActiveWorkflow()
    try? await artifacts.prune(preserving: [artifact])
  }

  private func failWorkflow(_ error: Error, recoveryCandidate: URL? = nil) async {
    stopCaptureUI()
    await recorder.cancel()

    let plan = ArtifactRecoveryPolicy.plan(
      currentWorkingURL: currentWorkingURL,
      existingLastArtifact: lastArtifact,
      recorderOutputURL: (error as? ScreenCaptureRecorderError)?.outputURL,
      explicitRecoveryURL: recoveryCandidate,
      isPlausible: isPlausibleArtifact
    )
    lastArtifact = plan.preservedArtifact
    for artifact in plan.abandonedArtifacts { await artifacts.remove(artifact) }
    currentWorkingURL = nil
    clearActiveWorkflow()
    transition(.failed(error.localizedDescription))
    statusMessage = error.localizedDescription
  }

  private func ownsStartingWorkflow(_ id: UInt64) -> Bool {
    id == workflowID && phase == .starting && !isTerminating
  }

  private func stopCaptureUI() {
    autoStopTask?.cancel()
    autoStopTask = nil
    resolveTask?.cancel()
    resolveTask = nil
    recordingPanel.hide()
    isPickerDrivenCapture = false
    picker.deactivate()
  }

  private func clearActiveWorkflow() {
    captureScreen = nil
    activeSettings = nil
    recordingStartedAt = nil
  }

  private func removeCurrentWorkingArtifact() async {
    guard let currentWorkingURL else { return }
    await artifacts.remove(currentWorkingURL)
    self.currentWorkingURL = nil
  }

  private func preserveOrRemoveWorkingArtifact() {
    guard let working = currentWorkingURL else { return }
    if isPlausibleArtifact(working) {
      lastArtifact = working
    } else {
      Task { [artifacts] in await artifacts.remove(working) }
    }
    currentWorkingURL = nil
  }

  private func isPlausibleArtifact(_ url: URL) -> Bool {
    guard url.isFileURL,
      let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    else { return false }
    return values.isRegularFile == true && (values.fileSize ?? 0) > 0
  }

  func cancelShortcutRecording() {
    guard editingShortcut != nil else { return }
    finishShortcutRecording()
    statusMessage = "Shortcut unchanged"
  }

  private func handleExistingShortcut(_ mode: CaptureMode) {
    if editingShortcut == mode {
      cancelShortcutRecording()
    } else {
      statusMessage = "That shortcut is assigned to the other capture mode."
      NSSound.beep()
    }
  }

  private func handleShortcutEvent(_ event: NSEvent) {
    guard let mode = editingShortcut else { return }
    if event.keyCode == 53 {
      cancelShortcutRecording()
      return
    }

    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    var modifiers: ShortcutModifiers = []
    if flags.contains(.command) { modifiers.insert(.command) }
    if flags.contains(.option) { modifiers.insert(.option) }
    if flags.contains(.control) { modifiers.insert(.control) }
    if flags.contains(.shift) { modifiers.insert(.shift) }
    guard !modifiers.isEmpty else {
      statusMessage = "Include Command, Option, Control, or Shift"
      NSSound.beep()
      return
    }

    let shortcut = GlobalShortcut(
      keyCode: UInt32(event.keyCode),
      keyLabel: Self.keyLabel(for: event),
      modifiers: modifiers
    )
    if let existing = settings.mode(for: shortcut) {
      handleExistingShortcut(existing)
      return
    }
    do {
      try hotKey.register(shortcut, for: mode)
      settings[shortcutFor: mode] = shortcut
      persistSettings()
      finishShortcutRecording()
      statusMessage = "Shortcut set to \(shortcut.displayName)"
    } catch {
      statusMessage = error.localizedDescription
      NSSound.beep()
    }
  }

  private func finishShortcutRecording() {
    if let shortcutMonitor { NSEvent.removeMonitor(shortcutMonitor) }
    shortcutMonitor = nil
    editingShortcut = nil
  }

  private func persistSettings() {
    persistence.save(settings)
  }

  private func transition(_ event: CaptureEvent) {
    if machine.handle(event) { phase = machine.phase }
  }

  private static func keyLabel(for event: NSEvent) -> String {
    let special: [UInt16: String] = [
      36: "↩", 48: "⇥", 49: "Space", 51: "⌫",
      123: "←", 124: "→", 125: "↓", 126: "↑",
    ]
    if let label = special[event.keyCode] { return label }
    let value = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines)
    return value?.isEmpty == false ? value!.uppercased() : "Key \(event.keyCode)"
  }
}
