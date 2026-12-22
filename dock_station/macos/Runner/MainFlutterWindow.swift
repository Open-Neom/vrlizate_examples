import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    let available = self.screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 900)
    self.setContentSize(NSSize(width: min(1180, available.width - 40), height: min(800, available.height - 80)))
    self.center()
    RegisterGeneratedPlugins(registry: flutterViewController)
    DockDesktopVisionPlugin.register(
      with: flutterViewController.registrar(forPlugin: "DockDesktopVisionPlugin")
    )
    super.awakeFromNib()
  }
}
