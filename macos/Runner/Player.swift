import AVFoundation
import MediaPlayer

struct Song {
  let id, file, title, artist, album: String
  let gainDb: Double
  /// The part to play; toMs is 0 for up to the end of the file.
  var fromMs = 0
  var toMs = 0
}

/// What another device plays, while that is controlled from this Mac.
struct Elsewhere {
  let title, artist, album: String
  let playing: Bool
  let positionMs, durationMs: Int
}

/// Plays the current song and runs on into the next one, without a gap if both
/// have the same audio format. Everything about the queue is decided in Dart.
/// Must be used on the main thread.
final class Player {
  private struct Item {
    let song: Song
    let file: AVAudioFile
    var rate: Double { file.processingFormat.sampleRate }
    /// The part to play, in frames. Everyone else sees only this part.
    var first: AVAudioFramePosition { min(frame(song.fromMs), max(0, file.length - 1)) }
    var end: AVAudioFramePosition {
      song.toMs > song.fromMs ? min(frame(song.toMs), file.length) : file.length
    }
    var ms: Int { Int(Double(end - first) / rate * 1000) }
    func frame(_ ms: Int) -> AVAudioFramePosition {
      AVAudioFramePosition(Double(ms) / 1000 * rate)
    }
  }

  private let send: (String, Any?) -> Void
  private let engine = AVAudioEngine()
  private let node = AVAudioPlayerNode()
  private let gain = AVAudioUnitEQ(numberOfBands: 1)
  private var format: AVAudioFormat?
  private var timer: Timer?

  private var current: Item?
  private var next: Song?
  /// The next song, once it is lined up behind the current one.
  private var queued: Item?
  private var playing = false

  /// Where in the current file playback last started, in frames, and when that
  /// was on the node's clock.
  private var startFrame: AVAudioFramePosition = 0
  private var startTime: AVAudioFramePosition = 0
  /// Callbacks of songs that were stopped carry an older number.
  private var run = 0

  /// Shown in Control Center instead of the current song, and what the media keys
  /// are for.
  var elsewhere: Elsewhere? {
    didSet {
      stayAwake(elsewhere?.playing == true)
      showNowPlaying()
    }
  }
  /// Whether Control Center may only show the buttons, and not which song it is.
  /// Dart leaves it out of [elsewhere] itself.
  var songHidden = false {
    didSet { showNowPlaying() }
  }
  /// Called with what is pressed meanwhile.
  var sendElsewhere: (String, Any?) -> Void = { _, _ in }
  private var activity: NSObjectProtocol?

  init(send: @escaping (String, Any?) -> Void) {
    self.send = send
    engine.attach(node)
    engine.attach(gain)
    NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
    ) { [weak self] _ in
      // Headphones came or went, which stops the engine.
      guard let self, self.playing else { return }
      self.start(at: self.frame)
    }
    setUpMediaKeys()
  }

  func open(_ song: Song, play: Bool, startMs: Int) {
    halt()
    next = nil
    playing = play
    guard load(song) else { return }
    startFrame = clamp(Int(current!.first + current!.frame(startMs)))
    if play { start(at: startFrame) }
    sendPlaying()
    sendPosition()
  }

  func setNext(_ song: Song?) {
    next = song
    if queued != nil {
      // It is already lined up, and can only be taken out by starting over.
      queued = nil
      if playing { start(at: frame) }
    }
  }

  func setGain(_ db: Double) {
    gain.globalGain = Float(min(max(db, -60), 12))
  }

  /// 0 to 100, in steps that sound even.
  func setVolume(_ volume: Double) {
    engine.mainMixerNode.outputVolume = Float(pow(volume / 100, 3))
  }

  func play() {
    guard current != nil, !playing else { return }
    playing = true
    start(at: startFrame)
    sendPlaying()
  }

  func pause() {
    guard playing else { return }
    let at = frame
    playing = false
    halt()
    startFrame = at
    sendPlaying()
    sendPosition()
  }

  /// Unloads the songs, which also clears Control Center.
  func stop() {
    halt()
    current = nil
    next = nil
    playing = false
    sendPlaying()
  }

  func seek(ms: Int) {
    guard let current else { return }
    let at = clamp(Int(current.first + current.frame(ms)))
    if playing {
      start(at: at)
    } else {
      startFrame = at
    }
    sendPosition()
  }

  /// The frame of the current file that is being heard.
  private var frame: AVAudioFramePosition {
    guard playing, let current, let now = node.lastRenderTime, now.isSampleTimeValid,
      let time = node.playerTime(forNodeTime: now)
    else { return startFrame }
    let played = Double(time.sampleTime) / time.sampleRate * current.rate
    return clamp(Int(startFrame) + max(0, Int(played) - Int(startTime)))
  }

  private func clamp(_ frame: Int) -> AVAudioFramePosition {
    // Something has to be left to play, so that the end gets reported.
    guard let current else { return 0 }
    return min(max(current.first, AVAudioFramePosition(frame)), max(current.first, current.end - 1))
  }

  /// Makes [song] the current one. Reports it if the file can't be played.
  private func load(_ song: Song) -> Bool {
    let url = URL(fileURLWithPath: song.file)
    guard let file = try? AVAudioFile(forReading: url), file.length > 0 else {
      current = nil
      send("failed", nil)
      // Dart may only be about to say which song is next.
      let run = run
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
        if let self, self.run == run { self.ended() }
      }
      return false
    }
    current = Item(song: song, file: file)
    startFrame = current!.first
    setGain(song.gainDb)
    send("duration", current!.ms)
    return true
  }

  private func finish() {
    halt()
    current = nil
    playing = false
    sendPlaying()
    send("completed", nil)
  }

  private func halt() {
    run += 1
    queued = nil
    timer?.invalidate()
    timer = nil
    node.stop()
    engine.pause()
  }

  private func start(at frame: AVAudioFramePosition) {
    guard let current else { return }
    halt()
    if format != current.file.processingFormat {
      format = current.file.processingFormat
      engine.stop()
      engine.connect(node, to: gain, format: format)
      engine.connect(gain, to: engine.mainMixerNode, format: format)
    }
    startFrame = frame
    startTime = 0
    schedule(current, from: frame)
    do {
      try engine.start()
    } catch {
      playing = false // There is nothing to play through.
      sendPlaying()
      return
    }
    node.play()
    let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  private func schedule(_ item: Item, from frame: AVAudioFramePosition) {
    let run = run
    node.scheduleSegment(
      item.file, startingFrame: frame, frameCount: AVAudioFrameCount(item.end - frame), at: nil,
      completionCallbackType: .dataPlayedBack
    ) { [weak self] _ in
      DispatchQueue.main.async {
        guard let self, self.run == run else { return }
        self.ended()
      }
    }
  }

  private func tick() {
    sendPosition()
    guard queued == nil, let current, let next,
      Double(current.end - frame) / current.rate < 4,
      let file = try? AVAudioFile(forReading: URL(fileURLWithPath: next.file)),
      file.length > 0, file.processingFormat == format
    else { return }
    let item = Item(song: next, file: file)
    queued = item
    schedule(item, from: item.first)
  }

  private func ended() {
    if let item = queued, let last = current {
      startTime += last.end - startFrame
      startFrame = item.first
      current = item
      queued = nil
      next = nil
      setGain(item.song.gainDb)
      send("advanced", item.song.id)
      send("duration", item.ms)
      showNowPlaying()
    } else if let song = next {
      next = nil
      send("advanced", song.id)
      if load(song) {
        if playing { start(at: startFrame) }
        showNowPlaying()
      }
    } else {
      finish()
    }
  }

  private func sendPlaying() {
    send("playing", playing)
    showNowPlaying()
  }

  private func sendPosition() {
    guard let current else { return }
    send("position", Int((Double(frame - current.first) / current.rate * 1000).rounded()))
  }

  // MARK: Media keys and Control Center

  private func setUpMediaKeys() {
    let keys = MPRemoteCommandCenter.shared()
    func on(_ command: MPRemoteCommand, _ action: @escaping (Player) -> Void) {
      command.addTarget { [weak self] _ in
        if let self { action(self) }
        return .success
      }
    }
    on(keys.playCommand) { $0.press(.play) }
    on(keys.pauseCommand) { $0.press(.pause) }
    on(keys.togglePlayPauseCommand) { $0.press(.toggle) }
    on(keys.nextTrackCommand) { $0.press(.next) }
    on(keys.previousTrackCommand) { $0.press(.previous) }
    keys.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let event = event as? MPChangePlaybackPositionCommandEvent else {
        return .commandFailed
      }
      self?.pressSeek(ms: Int(event.positionTime * 1000))
      return .success
    }
  }

  /// The names are those that Dart knows.
  enum Key: String {
    case play, pause, toggle, next, previous
  }

  func press(_ key: Key) {
    if elsewhere != nil { return sendElsewhere(key.rawValue, nil) }
    switch key {
    case .play: if !playing { send("toggle", nil) }
    case .pause: pause()
    case .toggle: send("toggle", nil)
    case .next: send("skip", true)
    case .previous: send("skip", false)
    }
  }

  func pressSeek(ms: Int) {
    if elsewhere != nil { return sendElsewhere("seek", ms) }
    seek(ms: ms)
    showNowPlaying()
  }

  /// macOS slows down apps that make no sound and aren't in front, which could
  /// lose the connection. The Mac itself may still go to sleep.
  private func stayAwake(_ on: Bool) {
    if on, activity == nil {
      activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Controlling another device")
    } else if !on, let activity {
      ProcessInfo.processInfo.endActivity(activity)
      self.activity = nil
    }
  }

  private func showNowPlaying() {
    let center = MPNowPlayingInfoCenter.default()
    if let elsewhere {
      center.nowPlayingInfo = [
        MPMediaItemPropertyTitle: elsewhere.title,
        MPMediaItemPropertyArtist: elsewhere.artist,
        MPMediaItemPropertyAlbumTitle: elsewhere.album,
        MPMediaItemPropertyPlaybackDuration: Double(elsewhere.durationMs) / 1000,
        MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(elsewhere.positionMs) / 1000,
        MPNowPlayingInfoPropertyPlaybackRate: elsewhere.playing ? 1.0 : 0.0,
      ]
      center.playbackState = elsewhere.playing ? .playing : .paused
      return
    }
    guard let current else {
      center.nowPlayingInfo = nil
      center.playbackState = .stopped
      return
    }
    center.nowPlayingInfo = [
      MPMediaItemPropertyTitle: songHidden ? "Music Player" : current.song.title,
      MPMediaItemPropertyArtist: songHidden ? "" : current.song.artist,
      MPMediaItemPropertyAlbumTitle: songHidden ? "" : current.song.album,
      MPMediaItemPropertyPlaybackDuration: Double(current.ms) / 1000,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(frame - current.first) / current.rate,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
    ]
    center.playbackState = playing ? .playing : .paused
  }
}
