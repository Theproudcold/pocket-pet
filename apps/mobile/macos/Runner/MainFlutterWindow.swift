import Cocoa
import FlutterMacOS

/// 主控制台 / 工作台窗口（标准标题栏、可缩放、方向 A 瓷白画布）
class MainFlutterWindow: NSWindow {
  override var canBecomeKey: Bool {
    return true
  }

  override var canBecomeMain: Bool {
    return true
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let defaultSize = NSSize(width: 980, height: 680)
    let porcelain = NSColor(
      calibratedRed: 0.969,
      green: 0.965,
      blue: 0.949,
      alpha: 1.0
    )
    self.contentViewController = flutterViewController
    self.title = "Pocket Pet · 釉丸"
    self.minSize = NSSize(width: 720, height: 540)
    self.backgroundColor = porcelain
    flutterViewController.backgroundColor = porcelain
    self.titlebarAppearsTransparent = true
    self.isMovableByWindowBackground = true
    self.isReleasedWhenClosed = false
    self.setContentSize(defaultSize)
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    if let appDelegate = NSApp.delegate as? AppDelegate {
      appDelegate.attachFlutterBridge(window: self, controller: flutterViewController)
    }

    super.awakeFromNib()
  }
}

/// 独立无边框透明自由桌宠窗口：与控制台工作台完全并存，浮于桌面任意位置且不抢占其他 App 主窗焦点高亮
class DesktopPetWindow: NSWindow {
  override var canBecomeKey: Bool {
    return true
  }

  override var canBecomeMain: Bool {
    return false
  }
}
