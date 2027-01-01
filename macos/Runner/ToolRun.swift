import Foundation

/// The sandbox keeps the app from running programs that the user installed, so a
/// helper in Contents/XPCServices, which is not in the sandbox, runs yt-dlp and
/// ffmpeg. It does so in a folder of its own, because macOS guards the app's
/// folders against others; files go back and forth as open files.
/// This file is part of both. There is one connection for each run.
@objc(ToolProtocol) protocol ToolProtocol {
  /// Puts a file in the helper's folder.
  func add(_ name: String, _ file: FileHandle)
  /// Replies whether the tool is installed.
  func start(_ tool: String, _ arguments: [String], reply: @escaping (Bool) -> Void)
  func stop()
}

@objc(ToolClientProtocol) protocol ToolClientProtocol {
  func output(_ data: Data, isError: Bool)
  /// A new file in the helper's folder. All of them come before [finished].
  func made(_ name: String, _ file: FileHandle)
  func finished(_ code: Int32)
}

/// Copies in parts, so that a long song isn't in memory as a whole.
func copyFile(_ file: FileHandle, to path: String) throws {
  guard FileManager.default.createFile(atPath: path, contents: nil),
    let out = FileHandle(forWritingAtPath: path)
  else { throw CocoaError(.fileWriteUnknown) }
  defer { try? out.close() }
  while let part = try file.read(upToCount: 1 << 20), !part.isEmpty {
    try out.write(contentsOf: part)
  }
}

/// The files in a folder, without those in folders below it.
func filesIn(_ folder: URL) throws -> [URL] {
  try FileManager.default.contentsOfDirectory(
    at: folder, includingPropertiesForKeys: [.isRegularFileKey]
  ).filter { try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true }
}

/// A run of yt-dlp or ffmpeg that seems to happen in [directory]: the tool gets
/// the files in it, and those that it makes are there when it has finished.
/// Calls back on the main thread.
final class ToolRun: NSObject, ToolClientProtocol {
  static let service = "com.mikeyaworski.music-player.tools"

  private let directory: String
  private let onOutput: (Data, Bool) -> Void
  private let onFinished: (Int32) -> Void
  private let connection = NSXPCConnection(serviceName: ToolRun.service)
  private var isFinished = false
  private var copyFailed = false

  init(
    directory: String, onOutput: @escaping (Data, Bool) -> Void,
    onFinished: @escaping (Int32) -> Void
  ) {
    self.directory = directory
    self.onOutput = onOutput
    self.onFinished = onFinished
  }

  /// Tells whether the tool is installed. Nothing else is called if it isn't.
  func start(_ tool: String, _ arguments: [String], _ started: @escaping (Bool) -> Void) {
    connection.remoteObjectInterface = NSXPCInterface(with: ToolProtocol.self)
    connection.exportedInterface = NSXPCInterface(with: ToolClientProtocol.self)
    connection.exportedObject = self
    connection.interruptionHandler = { [weak self] in self?.fail("The helper stopped") }
    connection.resume()

    var answered = false
    let answer = { (found: Bool) in
      DispatchQueue.main.async {
        if answered { return }
        answered = true
        if !found { self.close() }
        started(found)
      }
    }
    let helper =
      connection.remoteObjectProxyWithErrorHandler { error in
        answer(true)
        self.fail(error.localizedDescription)
      } as! ToolProtocol
    do {
      for url in try filesIn(URL(fileURLWithPath: directory)) {
        helper.add(url.lastPathComponent, try FileHandle(forReadingFrom: url))
      }
    } catch {
      answer(true)
      return fail(error.localizedDescription)
    }
    let inside = directory + "/"
    helper.start(
      tool,
      arguments.map { $0.hasPrefix(inside) ? "./" + $0.dropFirst(inside.count) : $0 },
      reply: answer)
  }

  func stop() {
    if !isFinished { (connection.remoteObjectProxy as? ToolProtocol)?.stop() }
  }

  func output(_ data: Data, isError: Bool) {
    DispatchQueue.main.async { if !self.isFinished { self.onOutput(data, isError) } }
  }

  func made(_ name: String, _ file: FileHandle) {
    do {
      try copyFile(file, to: directory + "/" + (name as NSString).lastPathComponent)
    } catch {
      copyFailed = true
      output(Data("ERROR: \(error.localizedDescription)\n".utf8), isError: true)
    }
  }

  func finished(_ code: Int32) {
    let result = copyFailed ? 1 : code
    DispatchQueue.main.async {
      if self.isFinished { return }
      self.close()
      self.onFinished(result)
    }
  }

  private func fail(_ reason: String) {
    output(Data("ERROR: \(reason)\n".utf8), isError: true)
    finished(1)
  }

  private func close() {
    isFinished = true
    connection.invalidate()
  }
}
