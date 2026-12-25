import Cocoa

/// The sandbox keeps the app from replacing itself, so a helper in
/// Contents/XPCServices, which is not in the sandbox, does only that.
/// This file is part of both.
@objc(InstallerProtocol) protocol InstallerProtocol {
  /// Replies with what went wrong, if anything.
  func install(_ image: FileHandle, reply: @escaping (String?) -> Void)
}

enum SelfUpdate {
  static let service = "com.offlinemusic.music-player.installer"

  /// Replaces this app with the one in a disk image.
  static func install(_ image: String, _ done: @escaping (String?) -> Void) {
    guard let file = FileHandle(forReadingAtPath: image) else {
      return done("The download is gone.")
    }
    let connection = NSXPCConnection(serviceName: service)
    connection.remoteObjectInterface = NSXPCInterface(with: InstallerProtocol.self)
    connection.resume()
    var finished = false
    let finish = { (problem: String?) in
      DispatchQueue.main.async {
        if finished { return }
        finished = true
        connection.invalidate()
        done(problem)
      }
    }
    let installer = connection.remoteObjectProxyWithErrorHandler {
      finish("Couldn't install the update: \($0.localizedDescription)")
    }
    (installer as! InstallerProtocol).install(file, reply: finish)
  }

  /// Starts the app that is now in this one's place, and ends this one.
  static func restart(_ done: @escaping (Bool) -> Void) {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) {
      _, error in
      DispatchQueue.main.async {
        done(error == nil)
        if error == nil { NSApp.terminate(nil) }
      }
    }
  }
}
