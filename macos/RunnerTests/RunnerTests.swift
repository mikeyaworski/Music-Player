import MediaPlayer
import XCTest

@testable import music_player

final class RunnerTests: XCTestCase {
  private func fixture(_ name: String) -> String {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("../../test/fixtures/\(name)").standardizedFileURL.path
  }

  private func song(_ name: String) -> Song {
    Song(id: name, file: fixture(name), title: name, artist: "", album: "", gainDb: 0)
  }

  func testMeasuresLoudness() throws {
    // The same values that ffmpeg's ebur128 filter gives.
    let r = try XCTUnwrap(LoudnessMeter.measure(fixture("a.flac")))
    XCTAssertEqual(r[0], -21.8, accuracy: 0.5)
    XCTAssertEqual(r[1], -18.1, accuracy: 0.3)
    XCTAssertNil(LoudnessMeter.measure(fixture("missing.flac")))
  }

  func testReadsEveryFormat() {
    for name in ["a.flac", "a.m4a", "a.wav", "v24.mp3", "a.ogg", "a.opus"] {
      XCTAssertNotNil(LoudnessMeter.measure(fixture(name)), name)
    }
  }

  func testPlaysOnThroughSongsOfDifferentFormats() {
    var events: [String] = []
    let done = expectation(description: "completed")
    var player: Player!
    player = Player { name, value in
      if name == "position" { return }
      events.append(value == nil ? name : "\(name) \(value!)")
      if name == "advanced", value as? String == "a.wav" { player.setNext(self.song("v24.mp3")) }
      if name == "completed" { done.fulfill() }
    }
    player.setVolume(0)
    player.open(song("a.flac"), play: true, startMs: 0)
    player.setNext(song("a.wav"))
    wait(for: [done], timeout: 20)
    print("EVENTS \(events)")
    XCTAssertEqual(events.filter { $0.hasPrefix("advanced") }, ["advanced a.wav", "advanced v24.mp3"])
    XCTAssertFalse(events.contains("failed"))
  }

  func testShowsAnotherDeviceAndPassesOnTheKeys() {
    var here: [String] = []
    var there: [String] = []
    let player = Player { name, _ in here.append(name) }
    player.sendElsewhere = { name, value in there.append(value == nil ? name : "\(name) \(value!)") }
    player.setVolume(0)
    player.open(song("a.flac"), play: false, startMs: 0)
    here = []
    let center = MPNowPlayingInfoCenter.default()
    func title() -> String? { center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String }
    XCTAssertEqual(title(), "a.flac")

    player.elsewhere = Elsewhere([
      "title": "Far away", "artist": "Someone · Phone", "album": "", "playing": true,
      "positionMs": 5000, "durationMs": 9000, "volume": NSNull(),
    ])
    XCTAssertEqual(title(), "Far away")
    XCTAssertEqual(center.playbackState, .playing)
    XCTAssertEqual(
      center.nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 5)
    player.press(.pause)
    player.press(.toggle)
    player.press(.next)
    player.pressSeek(ms: 1000)
    XCTAssertEqual(there, ["pause", "toggle", "next", "seek 1000"])
    XCTAssertEqual(here, [])

    player.elsewhere = Elsewhere(nil)
    XCTAssertEqual(title(), "a.flac")
    XCTAssertEqual(center.playbackState, .paused)
    player.press(.next)
    XCTAssertEqual(here, ["skip"])
    XCTAssertEqual(there.count, 4)
  }

  func testHidesTheSong() {
    var pressed: [String] = []
    let player = Player { name, _ in pressed.append(name) }
    player.setVolume(0)
    player.songHidden = true
    player.open(song("a.flac"), play: false, startMs: 0)
    let center = MPNowPlayingInfoCenter.default()
    func title() -> String? { center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String }
    XCTAssertEqual(title(), "Music Player")
    XCTAssertFalse("\(center.nowPlayingInfo!)".contains("a.flac"))
    player.press(.next)
    XCTAssertEqual(pressed.last, "skip")
    player.songHidden = false
    XCTAssertEqual(title(), "a.flac")
  }

  func testPauseKeepsThePlaceAndSeekMovesIt() {
    var position = -1
    let player = Player { name, value in
      if name == "position" { position = value as! Int }
    }
    player.setVolume(0)
    player.open(song("a.flac"), play: false, startMs: 700)
    XCTAssertEqual(position, 700, accuracy: 2)
    player.play()
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    player.pause()
    let paused = position
    XCTAssertTrue((900...1400).contains(paused), "\(paused)")
    player.seek(ms: 100)
    XCTAssertEqual(position, 100, accuracy: 2)
  }

  func testPlaysOnlyThePartItIsGiven() {
    var position = -1
    var furthest = -1
    var duration = -1
    let done = expectation(description: "completed")
    let player = Player { name, value in
      if name == "position" { position = value as! Int }
      if name == "duration" { duration = value as! Int }
      if name == "completed" { done.fulfill() }
      furthest = max(furthest, position)
    }
    player.setVolume(0)
    var part = song("a.flac")
    part.fromMs = 500
    part.toMs = 1500
    player.open(part, play: false, startMs: 200)
    XCTAssertEqual(duration, 1000, accuracy: 2)
    XCTAssertEqual(position, 200, accuracy: 2)
    player.seek(ms: 5000)
    XCTAssertEqual(position, 1000, accuracy: 2)
    player.seek(ms: 0)
    player.play()
    wait(for: [done], timeout: 10)
    XCTAssertLessThanOrEqual(furthest, 1050)
  }

  /// Runs a tool in [folder] and gives its exit code and output, or nil if there
  /// is no such tool. Stops it after [stopAfter] seconds.
  private func run(
    _ tool: String, _ arguments: [String], in folder: URL, stopAfter: Double? = nil
  ) -> (code: Int32, output: String)? {
    var result: (code: Int32, output: String)?
    var output = Data()
    let done = expectation(description: "finished")
    let run = ToolRun(
      directory: folder.path, onOutput: { data, _ in output.append(data) },
      onFinished: {
        result = ($0, String(decoding: output, as: UTF8.self))
        done.fulfill()
      })
    run.start(tool, arguments) { found in
      if !found { return done.fulfill() }
      if let stopAfter {
        DispatchQueue.main.asyncAfter(deadline: .now() + stopAfter) { run.stop() }
      }
    }
    wait(for: [done], timeout: 60)
    return result
  }

  private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    return folder
  }

  func testRunsToolsOutsideOfTheSandbox() throws {
    let folder = try temporaryFolder()
    let version = try XCTUnwrap(run("yt-dlp", ["--version"], in: folder))
    XCTAssertEqual(version.code, 0, version.output)
    XCTAssertTrue(version.output.hasPrefix("20"), version.output)

    // The way the importer does it, with a name that looks like an option.
    let song = folder.appendingPathComponent("-song.m4a")
    let tagged = folder.appendingPathComponent("tagged.m4a")
    try FileManager.default.copyItem(atPath: fixture("a.m4a"), toPath: song.path)
    let r = try XCTUnwrap(
      run(
        "ffmpeg",
        [
          "-nostdin", "-v", "error", "-y", "-i", song.path, "-map", "0:a:0", "-c", "copy",
          "-metadata", "title=Café", tagged.path,
        ], in: folder))
    XCTAssertEqual(r.code, 0, r.output)
    XCTAssertNotNil(LoudnessMeter.measure(tagged.path))

    let failed = try XCTUnwrap(run("ffmpeg", ["-i", "missing.m4a"], in: folder))
    XCTAssertNotEqual(failed.code, 0)
    XCTAssertTrue(failed.output.contains("missing.m4a"), failed.output)
  }

  func testStopsATool() throws {
    let start = Date()
    let r = try XCTUnwrap(
      run(
        "ffmpeg", ["-re", "-f", "lavfi", "-i", "anullsrc", "-t", "50", "-f", "null", "-"],
        in: try temporaryFolder(), stopAfter: 1))
    XCTAssertNotEqual(r.code, 0)
    XCTAssertLessThan(Date().timeIntervalSince(start), 20)
  }

  func testRunsNothingButTheTools() throws {
    XCTAssertNil(run("ls", [], in: try temporaryFolder()))
  }

  func testSkipsABrokenFile() {
    var events: [String] = []
    let done = expectation(description: "completed")
    let player = Player { name, _ in
      if ["failed", "advanced", "completed"].contains(name) { events.append(name) }
      if name == "completed" { done.fulfill() }
    }
    player.setVolume(0)
    player.open(song("missing.mp3"), play: true, startMs: 0)
    player.setNext(song("a.wav"))
    wait(for: [done], timeout: 10)
    XCTAssertEqual(events, ["failed", "advanced", "completed"])
  }
}
