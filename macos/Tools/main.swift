import Foundation
import XPC

/// Where Homebrew, MacPorts, pip and the tools' own instructions put programs.
/// Apps don't get the PATH that is set up for the Terminal.
let folders: [String] = {
  let home = NSHomeDirectory()
  let usual = [
    "/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", home + "/.local/bin",
    home + "/bin", home + "/.deno/bin",
  ]
  let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
  return usual + path.split(separator: ":").map(String.init)
}()

/// Runs one tool in a temporary folder, for one connection.
final class Job: NSObject, ToolProtocol {
  private let client: ToolClientProtocol
  private let process = Process()
  private let folder = FileManager.default.temporaryDirectory
    .appendingPathComponent("music-player-\(UUID().uuidString)")
  private var added = Set<String>()
  private var problem: Error?

  init(client: ToolClientProtocol) {
    self.client = client
    super.init()
    attempt {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
  }

  private func attempt(_ work: () throws -> Void) {
    do { try work() } catch { problem = problem ?? error }
  }

  func add(_ name: String, _ file: FileHandle) {
    let name = (name as NSString).lastPathComponent
    added.insert(name)
    attempt { try copyFile(file, to: folder.appendingPathComponent(name).path) }
  }

  func start(_ tool: String, _ arguments: [String], reply: @escaping (Bool) -> Void) {
    // Nothing but these, whatever the app asks for.
    guard ["yt-dlp", "ffmpeg"].contains(tool),
      let program = folders.map({ $0 + "/" + tool })
        .first(where: FileManager.default.isExecutableFile)
    else { return reply(false) }

    let out = Pipe()
    let errors = Pipe()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = arguments
    process.currentDirectoryURL = folder
    // yt-dlp looks for ffmpeg and a JavaScript runtime itself.
    process.environment = ProcessInfo.processInfo.environment
      .merging(["PATH": folders.joined(separator: ":")]) { $1 }
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = out
    process.standardError = errors
    let done = DispatchGroup()
    done.enter()
    process.terminationHandler = { _ in done.leave() }
    attempt { if problem == nil { try process.run() } }
    reply(true)
    if let problem {
      client.output(Data("ERROR: \(problem.localizedDescription)\n".utf8), isError: true)
      return client.finished(1)
    }

    // Keeps macOS from ending the helper, which looks idle to it.
    xpc_transaction_begin()
    for (pipe, isError) in [(out, false), (errors, true)] {
      DispatchQueue.global().async(group: done) {
        while case let data = pipe.fileHandleForReading.availableData, !data.isEmpty {
          self.client.output(data, isError: isError)
        }
      }
    }
    done.notify(queue: .global()) {
      self.finish()
      xpc_transaction_end()
    }
  }

  private func finish() {
    var code = process.terminationStatus
    if process.terminationReason == .uncaughtSignal { code = 1 }
    if code == 0 {
      do {
        for url in try filesIn(folder) where !added.contains(url.lastPathComponent) {
          client.made(url.lastPathComponent, try FileHandle(forReadingFrom: url))
        }
      } catch {
        client.output(Data("ERROR: \(error.localizedDescription)\n".utf8), isError: true)
        code = 1
      }
    }
    client.finished(code)
    cleanUp()
  }

  func stop() {
    if process.isRunning { Job.end(process.processIdentifier) }
  }

  /// yt-dlp starts helper processes, which have to end as well.
  private static func end(_ pid: pid_t) {
    var children = [pid_t](repeating: 0, count: 256)
    proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<pid_t>.size))
    kill(pid, SIGKILL)
    for child in children where child > 0 { end(child) }
  }

  func cleanUp() {
    try? FileManager.default.removeItem(at: folder)
  }
}

final class Tools: NSObject, NSXPCListenerDelegate {
  func listener(_: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
    connection.remoteObjectInterface = NSXPCInterface(with: ToolClientProtocol.self)
    connection.exportedInterface = NSXPCInterface(with: ToolProtocol.self)
    let job = Job(client: connection.remoteObjectProxy as! ToolClientProtocol)
    connection.exportedObject = job
    // Also when the app quits.
    connection.invalidationHandler = {
      job.stop()
      job.cleanUp()
    }
    connection.resume()
    return true
  }
}

let tools = Tools()
let listener = NSXPCListener.service()
listener.delegate = tools
listener.resume()
