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

  func testReportsWhichFormatsWork() {
    for name in ["a.flac", "a.m4a", "a.wav", "v24.mp3", "a.ogg", "a.opus"] {
      print("FORMAT \(name): \(LoudnessMeter.measure(fixture(name)).map { "\($0)" } ?? "no")")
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
