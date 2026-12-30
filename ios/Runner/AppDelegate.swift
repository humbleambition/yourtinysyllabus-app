import AuthenticationServices
import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate,
  ASWebAuthenticationPresentationContextProviding, AVAudioPlayerDelegate
{
  static weak var shared: AppDelegate?

  private static let oauthChannelName = "com.striatumos.yourtinysyllabus/oauth"
  private static let shareChannelName = "com.striatumos.yourtinysyllabus/share_intake"
  private static let audioChannelName = "com.striatumos.yourtinysyllabus/studio_audio"
  private static let appGroupId = "group.com.striatumos.yourtinysyllabus"

  private var oauthSession: ASWebAuthenticationSession?
  private var shareChannel: FlutterMethodChannel?
  private var pendingSharePayload: [String: Any]?

  private var voiceRecorder: AVAudioRecorder?
  private var activeRecordingPath: String?
  private var recordingStartedAt: Date?

  private var voicePlayer: AVAudioPlayer?
  private var musicPlayer: AVAudioPlayer?
  private var sfxPlayers: Set<AVAudioPlayer> = []
  private var audioInterruptionObserver: NSObjectProtocol?
  private var audioRouteChangeObserver: NSObjectProtocol?

  deinit {
    if let obs = audioInterruptionObserver {
      NotificationCenter.default.removeObserver(obs)
    }
    if let obs = audioRouteChangeObserver {
      NotificationCenter.default.removeObserver(obs)
    }
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    AppDelegate.shared = self
    configurePlaybackAudioSession()
    installAudioSessionObservers()
    if let url = launchOptions?[.url] as? URL {
      _ = handleIncomingSharedURL(url)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func installAudioSessionObservers() {
    let center = NotificationCenter.default
    audioInterruptionObserver = center.addObserver(
      forName: AVAudioSession.interruptionNotification,
      object: AVAudioSession.sharedInstance(),
      queue: .main
    ) { [weak self] notification in
      guard let self = self else { return }
      guard
        let info = notification.userInfo,
        let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
        let type = AVAudioSession.InterruptionType(rawValue: rawType)
      else { return }
      if type == .ended && self.voiceRecorder == nil {
        self.configurePlaybackAudioSession()
      }
    }
    audioRouteChangeObserver = center.addObserver(
      forName: AVAudioSession.routeChangeNotification,
      object: AVAudioSession.sharedInstance(),
      queue: .main
    ) { [weak self] _ in
      guard let self = self, self.voiceRecorder == nil else { return }
      self.configurePlaybackAudioSession()
    }
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if handleIncomingSharedURL(url) {
      return true
    }
    return super.application(app, open: url, options: options)
  }

  override func applicationDidEnterBackground(_ application: UIApplication) {
    stopAllStudioAudio()
    deactivateAudioSession()
    super.applicationDidEnterBackground(application)
  }

  override func applicationWillEnterForeground(_ application: UIApplication) {
    configurePlaybackAudioSession()
    super.applicationWillEnterForeground(application)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()

    let oauthChannel = FlutterMethodChannel(
      name: AppDelegate.oauthChannelName,
      binaryMessenger: messenger
    )
    oauthChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      if call.method == "startAuthSession" {
        self.startOAuthSession(call: call, result: result)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    let shareCh = FlutterMethodChannel(
      name: AppDelegate.shareChannelName,
      binaryMessenger: messenger
    )
    shareCh.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      if call.method == "getInitialSharedMedia" {
        let payload = self.pendingSharePayload ?? self.drainAppGroupSharedMedia()
        self.pendingSharePayload = nil
        result(payload)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.shareChannel = shareCh

    let audioChannel = FlutterMethodChannel(
      name: AppDelegate.audioChannelName,
      binaryMessenger: messenger
    )
    audioChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      self.handleStudioAudioCall(call: call, result: result)
    }
  }

  // MARK: - Google OAuth (ASWebAuthenticationSession)

  private func startOAuthSession(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard
      let args = call.arguments as? [String: Any],
      let urlString = args["url"] as? String,
      let url = URL(string: urlString)
    else {
      result(FlutterError(code: "INVALID_ARGS", message: "Missing OAuth URL.", details: nil))
      return
    }
    let callbackScheme = (args["callbackScheme"] as? String) ?? "yourtinysyllabus"

    oauthSession?.cancel()
    let session = ASWebAuthenticationSession(
      url: url,
      callbackURLScheme: callbackScheme
    ) { [weak self] callbackURL, error in
      self?.oauthSession = nil
      if let error = error {
        let nsErr = error as NSError
        if nsErr.domain == ASWebAuthenticationSessionErrorDomain &&
          nsErr.code == ASWebAuthenticationSessionError.canceledLogin.rawValue
        {
          result(FlutterError(code: "CANCELLED", message: "Google sign-in was cancelled.", details: nil))
        } else {
          result(FlutterError(code: "AUTH_ERROR", message: error.localizedDescription, details: nil))
        }
        return
      }
      result(callbackURL?.absoluteString)
    }
    session.presentationContextProvider = self
    session.prefersEphemeralWebBrowserSession = false
    oauthSession = session
    if !session.start() {
      oauthSession = nil
      result(FlutterError(code: "AUTH_START_FAILED", message: "Could not start Google sign-in.", details: nil))
    }
  }

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    if let window = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) {
      return window
    }
    return scenes.flatMap({ $0.windows }).first ?? UIWindow()
  }

  // MARK: - iOS Share Sheet / Document Intake

  @discardableResult
  func handleIncomingSharedURL(_ url: URL) -> Bool {
    if url.scheme == "yourtinysyllabus" && url.host == "share-intake" {
      if let payload = drainAppGroupSharedMedia() {
        deliverSharePayload(payload)
        return true
      }
      return false
    }

    guard url.isFileURL else { return false }
    guard let item = copyIncomingFileToTemp(url: url) else { return false }
    deliverSharePayload(["items": [item], "text": ""])
    return true
  }

  private func deliverSharePayload(_ payload: [String: Any]) {
    if let channel = shareChannel {
      DispatchQueue.main.async {
        channel.invokeMethod("onSharedMediaReceived", arguments: payload)
      }
    } else {
      pendingSharePayload = payload
    }
  }

  private func copyIncomingFileToTemp(url: URL) -> [String: Any]? {
    let accessed = url.startAccessingSecurityScopedResource()
    defer {
      if accessed {
        url.stopAccessingSecurityScopedResource()
      }
    }
    let ext = url.pathExtension.lowercased()
    let mime = mimeTypeForExtension(ext)
    guard mime.hasPrefix("image/") || mime.hasPrefix("video/") else { return nil }

    let fm = FileManager.default
    let intakeDir = fm.temporaryDirectory.appendingPathComponent("shared_intake", isDirectory: true)
    try? fm.createDirectory(at: intakeDir, withIntermediateDirectories: true)
    let filename = url.lastPathComponent.isEmpty ? "shared.\(ext.isEmpty ? "jpg" : ext)" : url.lastPathComponent
    let dest = intakeDir.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000))_\(filename)")
    do {
      if fm.fileExists(atPath: dest.path) {
        try fm.removeItem(at: dest)
      }
      try fm.copyItem(at: url, to: dest)
      return [
        "path": dest.path,
        "filename": filename,
        "mimeType": mime,
      ]
    } catch {
      return nil
    }
  }

  private func drainAppGroupSharedMedia() -> [String: Any]? {
    let fm = FileManager.default
    guard let container = fm.containerURL(forSecurityApplicationGroupIdentifier: AppDelegate.appGroupId) else {
      return nil
    }
    let sharedDir = container.appendingPathComponent("SharedIntake", isDirectory: true)
    guard let files = try? fm.contentsOfDirectory(at: sharedDir, includingPropertiesForKeys: nil), !files.isEmpty else {
      return nil
    }
    var items: [[String: Any]] = []
    for file in files {
      if let item = copyIncomingFileToTemp(url: file) {
        items.append(item)
        try? fm.removeItem(at: file)
      }
    }
    if items.isEmpty { return nil }
    return ["items": items, "text": ""]
  }

  private func mimeTypeForExtension(_ ext: String) -> String {
    switch ext {
    case "jpg", "jpeg": return "image/jpeg"
    case "png": return "image/png"
    case "webp": return "image/webp"
    case "heic", "heif": return "image/heic"
    case "gif": return "image/gif"
    case "mp4", "m4v": return "video/mp4"
    case "mov": return "video/quicktime"
    case "webm": return "video/webm"
    default: return ""
    }
  }

  // MARK: - Parent Studio Audio Recording, Voice Playback & Dual-Bus Video Mixer

  private func handleStudioAudioCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]

    switch call.method {
    case "startVoiceRecording":
      guard let path = args["path"] as? String, !path.isEmpty else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing output path.", details: nil))
        return
      }
      startVoiceRecording(path: path, result: result)

    case "stopVoiceRecording":
      stopVoiceRecording(result: result)

    case "cancelVoiceRecording":
      cancelVoiceRecording()
      result(nil)

    case "playVoiceClip":
      guard let path = args["path"] as? String, !path.isEmpty else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing voice clip path.", details: nil))
        return
      }
      playVoiceClip(path: path, result: result)

    case "stopVoiceClip":
      stopVoiceClip()
      result(nil)

    case "playStudioMusic":
      guard let path = args["path"] as? String, !path.isEmpty else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing music path.", details: nil))
        return
      }
      let volume = Float((args["volume"] as? Double) ?? 0.35)
      let loop = (args["loop"] as? Bool) ?? true
      playStudioMusic(path: path, volume: volume, loop: loop, result: result)

    case "setStudioMusicVolume":
      let volume = Float((args["volume"] as? Double) ?? 0.35)
      musicPlayer?.volume = max(0, min(1, volume))
      result(nil)

    case "stopStudioMusic":
      stopStudioMusic()
      result(nil)

    case "playStudioSfx":
      guard let path = args["path"] as? String, !path.isEmpty else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing SFX path.", details: nil))
        return
      }
      let volume = Float((args["volume"] as? Double) ?? 0.9)
      playStudioSfx(path: path, volume: volume, result: result)

    case "ensurePlaybackSession":
      if voiceRecorder == nil {
        configurePlaybackAudioSession()
      }
      result(true)

    case "stopAllStudioAudio":
      stopAllStudioAudio()
      result(nil)

    case "disposeAudio":
      // Stop playback players without cancelling an active voice recording
      // owned by a sibling screen or recorder instance.
      stopPlaybackPlayers()
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startVoiceRecording(path: String, result: @escaping FlutterResult) {
    stopPlaybackPlayers()
    if let existing = voiceRecorder {
      existing.stop()
      voiceRecorder = nil
    }
    if let oldPath = activeRecordingPath {
      try? FileManager.default.removeItem(atPath: oldPath)
    }
    activeRecordingPath = nil
    recordingStartedAt = nil

    let session = AVAudioSession.sharedInstance()
    session.requestRecordPermission { [weak self] granted in
      DispatchQueue.main.async {
        guard let self = self else { return }
        guard granted else {
          result(FlutterError(code: "PERMISSION_DENIED", message: "Microphone permission denied.", details: nil))
          return
        }
        do {
          let url = URL(fileURLWithPath: path)
          try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
          )
          // Record in .playAndRecord with defaultToSpeaker; cleanly restored to
          // .playback on stop so voice notes play back at full speaker volume.
          try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.defaultToSpeaker, .allowBluetooth]
          )
          try session.setActive(true)

          let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 22050.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
          ]
          let recorder = try AVAudioRecorder(url: url, settings: settings)
          if !recorder.prepareToRecord() || !recorder.record() {
            self.configurePlaybackAudioSession()
            result(FlutterError(code: "RECORD_FAILED", message: "Could not start voice recording.", details: nil))
            return
          }
          self.voiceRecorder = recorder
          self.activeRecordingPath = path
          self.recordingStartedAt = Date()
          result(true)
        } catch {
          self.configurePlaybackAudioSession()
          result(FlutterError(code: "RECORD_ERROR", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func stopVoiceRecording(result: @escaping FlutterResult) {
    let path = activeRecordingPath
    let elapsedMs: Int
    if let started = recordingStartedAt {
      elapsedMs = max(250, Int(Date().timeIntervalSince(started) * 1000))
    } else {
      elapsedMs = 500
    }
    voiceRecorder?.stop()
    voiceRecorder = nil
    activeRecordingPath = nil
    recordingStartedAt = nil

    // Critical iOS transition: switch AVAudioSession back from .playAndRecord to
    // .playback immediately after stopping recording so playback works reliably.
    configurePlaybackAudioSession()

    let exists = path.map { FileManager.default.fileExists(atPath: $0) } ?? false
    result([
      "path": exists ? (path ?? "") : "",
      "durationMs": elapsedMs,
    ])
  }

  private func cancelVoiceRecording() {
    voiceRecorder?.stop()
    voiceRecorder = nil
    if let path = activeRecordingPath {
      try? FileManager.default.removeItem(atPath: path)
    }
    activeRecordingPath = nil
    recordingStartedAt = nil
    configurePlaybackAudioSession()
  }

  private func playVoiceClip(path: String, result: @escaping FlutterResult) {
    stopVoiceClip()
    configurePlaybackAudioSession()
    do {
      let url = URL(fileURLWithPath: path)
      let player = try AVAudioPlayer(contentsOf: url)
      player.delegate = self
      player.volume = 1.0
      player.prepareToPlay()
      player.play()
      voicePlayer = player
      result(nil)
    } catch {
      result(FlutterError(code: "PLAY_ERROR", message: error.localizedDescription, details: nil))
    }
  }

  private func stopVoiceClip() {
    voicePlayer?.stop()
    voicePlayer = nil
  }

  private func playStudioMusic(path: String, volume: Float, loop: Bool, result: @escaping FlutterResult) {
    stopStudioMusic()
    configurePlaybackAudioSession()
    do {
      let url = URL(fileURLWithPath: path)
      let player = try AVAudioPlayer(contentsOf: url)
      player.numberOfLoops = loop ? -1 : 0
      player.volume = max(0, min(1, volume))
      player.prepareToPlay()
      player.play()
      musicPlayer = player
      result(nil)
    } catch {
      result(FlutterError(code: "MUSIC_ERROR", message: error.localizedDescription, details: nil))
    }
  }

  private func stopStudioMusic() {
    musicPlayer?.stop()
    musicPlayer = nil
  }

  private func playStudioSfx(path: String, volume: Float, result: @escaping FlutterResult) {
    configurePlaybackAudioSession()
    do {
      let url = URL(fileURLWithPath: path)
      let player = try AVAudioPlayer(contentsOf: url)
      player.delegate = self
      player.volume = max(0, min(1, volume))
      player.prepareToPlay()
      player.play()
      sfxPlayers.insert(player)
      result(nil)
    } catch {
      result(FlutterError(code: "SFX_ERROR", message: error.localizedDescription, details: nil))
    }
  }

  private func stopPlaybackPlayers() {
    stopVoiceClip()
    stopStudioMusic()
    for player in sfxPlayers {
      player.stop()
    }
    sfxPlayers.removeAll()
  }

  private func stopAllStudioAudio() {
    cancelVoiceRecording()
    stopPlaybackPlayers()
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    if player === voicePlayer {
      voicePlayer = nil
    }
    sfxPlayers.remove(player)
  }

  private func configurePlaybackAudioSession() {
    let session = AVAudioSession.sharedInstance()
    do {
      // .playback ensures learning audio plays even when the physical mute switch is on.
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)
    } catch {
      NSLog("YTS AVAudioSession activation error: \(error.localizedDescription)")
    }
  }

  private func deactivateAudioSession() {
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setActive(false, options: .notifyOthersOnDeactivation)
    } catch {
      NSLog("YTS AVAudioSession deactivation error: \(error.localizedDescription)")
    }
  }
}
