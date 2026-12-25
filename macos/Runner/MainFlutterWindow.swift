import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var services: Services?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    contentViewController = flutterViewController
    title = "Music Player"
    appearance = NSAppearance(named: .darkAqua)
    contentMinSize = NSSize(width: 380, height: 480)
    setContentSize(NSSize(width: 1100, height: 720))
    center()
    setFrameAutosaveName("main")

    RegisterGeneratedPlugins(registry: flutterViewController)
    services = Services(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
