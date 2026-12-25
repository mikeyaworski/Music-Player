import Foundation
import Security

struct Problem: Error { let message: String }

final class Installer: NSObject, NSXPCListenerDelegate, InstallerProtocol {
  /// Only ever the app that this helper is in: X.app/Contents/XPCServices/this.
  private let app = Bundle.main.bundleURL
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  private let files = FileManager.default

  func listener(_: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
    connection.exportedInterface = NSXPCInterface(with: InstallerProtocol.self)
    connection.exportedObject = self
    connection.resume()
    return true
  }

  func install(_ image: FileHandle, reply: @escaping (String?) -> Void) {
    do {
      try replaceApp(from: image)
      reply(nil)
    } catch let problem as Problem {
      reply(problem.message)
    } catch {
      reply("Couldn't install the update: \(error.localizedDescription)")
    }
  }

  private func replaceApp(from image: FileHandle) throws {
    // macOS runs a downloaded app that wasn't moved yet from a read-only copy.
    if app.path.contains("/AppTranslocation/")
      || !files.isWritableFile(atPath: app.deletingLastPathComponent().path)
    {
      throw Problem(message: "Move Music Player to the Applications folder first.")
    }
    // On the same disk as the app, so that the swap is a rename.
    let work = try files.url(
      for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
    defer { try? files.removeItem(at: work) }

    let copy = work.appendingPathComponent("update.dmg")
    files.createFile(atPath: copy.path, contents: nil)
    let out = try FileHandle(forWritingTo: copy)
    while let part = try image.read(upToCount: 1 << 20), !part.isEmpty {
      try out.write(contentsOf: part)
    }
    try out.close()

    let mount = work.appendingPathComponent("mount")
    let new = work.appendingPathComponent("Music Player.app")
    try run(
      "/usr/bin/hdiutil", "attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint",
      mount.path, copy.path)
    defer { try? run("/usr/bin/hdiutil", "detach", "-force", mount.path) }
    try run("/usr/bin/ditto", mount.appendingPathComponent("Music Player.app").path, new.path)
    try check(new)
    _ = try files.replaceItemAt(app, withItemAt: new, options: .usingNewMetadataOnly)
  }

  /// It has to be this app, and complete.
  private func check(_ new: URL) throws {
    var code: SecStaticCode?
    let flags = SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSStrictValidate)
    guard Bundle(url: new)?.bundleIdentifier == Bundle(url: app)?.bundleIdentifier,
      SecStaticCodeCreateWithPath(new as CFURL, [], &code) == errSecSuccess, let code,
      SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    else { throw Problem(message: "The update is damaged. Try again later.") }
  }

  private func run(_ tool: String, _ arguments: String...) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
      throw Problem(message: "The update is damaged. Try again later.")
    }
  }
}

let installer = Installer()
let listener = NSXPCListener.service()
listener.delegate = installer
listener.resume()
