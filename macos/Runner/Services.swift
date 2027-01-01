import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

/// Connects the Dart side to playback, loudness measuring and the file system.
final class Services {
  private let player: Player
  private var tools: [Int: ToolRun] = [:]

  init(messenger: FlutterBinaryMessenger) {
    let playback = FlutterMethodChannel(name: "music_player/player", binaryMessenger: messenger)
    let player = Player { playback.invokeMethod($0, arguments: $1) }
    self.player = player
    playback.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "open":
        guard let args, let song = Song(args["track"]) else { break }
        player.open(
          song, play: args["play"] as? Bool ?? false, startMs: args["startMs"] as? Int ?? 0)
      case "setNext": player.setNext(Song(call.arguments))
      case "setGain": player.setGain(call.arguments as? Double ?? 0)
      case "setVolume": player.setVolume(call.arguments as? Double ?? 100)
      case "hideSong": player.songHidden = call.arguments as? Bool ?? false
      case "play": player.play()
      case "pause": player.pause()
      case "stop": player.stop()
      case "seek": player.seek(ms: call.arguments as? Int ?? 0)
      default: return result(FlutterMethodNotImplemented)
      }
      result(nil)
    }

    let elsewhere = FlutterMethodChannel(
      name: "music_player/elsewhere", binaryMessenger: messenger)
    player.sendElsewhere = { elsewhere.invokeMethod($0, arguments: $1) }
    elsewhere.setMethodCallHandler { call, result in
      guard call.method == "show" else { return result(FlutterMethodNotImplemented) }
      player.elsewhere = Elsewhere(call.arguments)
      result(nil)
    }

    let queue = DispatchQueue(label: "loudness", qos: .utility)
    FlutterMethodChannel(name: "music_player/loudness", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "measure", let file = call.arguments as? String else {
          return result(FlutterMethodNotImplemented)
        }
        queue.async {
          let reading = LoudnessMeter.measure(file)
          DispatchQueue.main.async { result(reading) }
        }
      }

    let tools = FlutterMethodChannel(name: "music_player/tools", binaryMessenger: messenger)
    tools.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "start":
        guard let self, let args = call.arguments as? [String: Any], let id = args["id"] as? Int,
          let tool = args["tool"] as? String, let arguments = args["args"] as? [String],
          let directory = args["directory"] as? String
        else { return result(false) }
        let run = ToolRun(
          directory: directory,
          onOutput: { data, isError in
            tools.invokeMethod(
              "output",
              arguments: [
                "id": id, "data": FlutterStandardTypedData(bytes: data), "isError": isError,
              ])
          },
          onFinished: { [weak self] code in
            self?.tools[id] = nil
            tools.invokeMethod("finished", arguments: ["id": id, "code": Int(code)])
          })
        self.tools[id] = run
        run.start(tool, arguments) { [weak self] found in
          if !found { self?.tools[id] = nil }
          result(found)
        }
      case "stop":
        self?.tools[call.arguments as? Int ?? 0]?.stop()
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }

    FlutterMethodChannel(name: "music_player/macos", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        let path = call.arguments as? String ?? ""
        switch call.method {
        case "dataDir": result(MusicFolder.dataDir())
        case "hasStorageAccess": result(MusicFolder.restore())
        case "pickFolder": MusicFolder.pick { result($0) }
        case "pickFile": UserFile.pick([.zip]) { result($0) }
        case "pickSongList": UserFile.pick([.commaSeparatedText, .zip]) { result($0) }
        case "pickSaveFile": UserFile.pickNew(named: path) { result($0) }
        case "showIcon":
          // In the Dock, for as long as the app runs. Without a picture, as for
          // purple, it is the app's own icon again.
          NSApp.applicationIconImage = NSImage(named: "Icon-\(path)")
          result(nil)
        case "openFolder": result(NSWorkspace.shared.open(URL(fileURLWithPath: path)))
        case "openLink":
          let link = URL(string: path)
          result(link?.scheme == "https" && NSWorkspace.shared.open(link!))
        case "showInFolder":
          let exists = FileManager.default.fileExists(atPath: path)
          if exists {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
          }
          result(exists)
        case "install":
          SelfUpdate.install(path) { problem in
            result(problem.map { FlutterError(code: "install", message: $0, details: nil) } ?? true)
          }
        case "restart": SelfUpdate.restart { result($0) }
        default: result(FlutterMethodNotImplemented)
        }
      }
  }
}

extension Song {
  init?(_ value: Any?) {
    guard let map = value as? [String: Any], let id = map["id"] as? String,
      let file = map["file"] as? String
    else { return nil }
    self.init(
      id: id, file: file, title: map["title"] as? String ?? "",
      artist: map["artist"] as? String ?? "", album: map["album"] as? String ?? "",
      gainDb: map["gainDb"] as? Double ?? 0,
      fromMs: map["fromMs"] as? Int ?? 0, toMs: map["toMs"] as? Int ?? 0)
  }
}

extension Elsewhere {
  init?(_ value: Any?) {
    guard let map = value as? [String: Any], let title = map["title"] as? String
    else { return nil }
    self.init(
      title: title, artist: map["artist"] as? String ?? "", album: map["album"] as? String ?? "",
      playing: map["playing"] as? Bool ?? false,
      positionMs: map["positionMs"] as? Int ?? 0, durationMs: map["durationMs"] as? Int ?? 0)
  }
}

/// Asks for a file. The sandbox lets the app use the chosen one until it quits.
enum UserFile {
  static func pick(_ types: [UTType], _ done: @escaping (String?) -> Void) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = types
    panel.begin { done($0 == .OK ? panel.url?.path : nil) }
  }

  static func pickNew(named name: String, _ done: @escaping (String?) -> Void) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.zip]
    panel.nameFieldStringValue = name
    panel.begin { done($0 == .OK ? panel.url?.path : nil) }
  }
}

/// The app runs in the sandbox, so it can only touch the folder that the user
/// chose. A bookmark keeps that permission for the next start.
enum MusicFolder {
  private static let key = "musicFolder"

  static func dataDir() -> String? {
    try? FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
    ).appendingPathComponent("Music Player").path
  }

  static func pick(_ done: @escaping (String?) -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.message = "Choose your music folder"
    panel.prompt = "Choose"
    panel.begin { response in
      guard response == .OK, let url = panel.url else { return done(nil) }
      save(url)
      done(url.path)
    }
  }

  private static func save(_ url: URL) {
    let bookmark = try? url.bookmarkData(options: .withSecurityScope)
    UserDefaults.standard.set(bookmark, forKey: key)
  }

  static func restore() -> Bool {
    guard let data = UserDefaults.standard.data(forKey: key) else { return false }
    var stale = false
    guard
      let url = try? URL(
        resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
      url.startAccessingSecurityScopedResource()
    else { return false }
    if stale { save(url) }
    return true
  }
}
