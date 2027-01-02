import Cocoa
import FlutterMacOS

private extension NSMenu {
  func submenu(_ title: String) -> NSMenu {
    let menu = NSMenu(title: title)
    addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
    return menu
  }

  // Leave the target unset so AppKit routes text actions through Flutter's first responder.
  func command(_ title: String, _ action: String, _ key: String = "",
               _ modifiers: NSEvent.ModifierFlags = .command) {
    let item = addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
    item.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
  }
}

@MainActor
func installMenus(_ app: NSApplication, delegate: AppDelegate) {
  let bar = NSMenu()
  app.mainMenu = bar
  let application = bar.submenu("DSH Go")
  delegate.applicationMenu = application
  application.command("About APP_NAME", "orderFrontStandardAboutPanel:")
  application.addItem(.separator())
  app.servicesMenu = application.submenu("Services")
  application.addItem(.separator())
  application.command("Hide APP_NAME", "hide:", "h")
  application.command("Hide Others", "hideOtherApplications:", "h", [.command, .option])
  application.command("Show All", "unhideAllApplications:")
  application.addItem(.separator())
  application.command("Quit APP_NAME", "terminate:", "q")

  let edit = bar.submenu("Edit")
  edit.command("Undo", "undo:", "z")
  edit.command("Redo", "redo:", "z", [.command, .shift])
  edit.addItem(.separator())
  edit.command("Cut", "cut:", "x")
  edit.command("Copy", "copy:", "c")
  edit.command("Paste", "paste:", "v")
  edit.command("Paste and Match Style", "pasteAsPlainText:", "v", [.command, .option, .shift])
  edit.command("Delete", "delete:")
  edit.command("Select All", "selectAll:", "a")
  let view = bar.submenu("View")
  view.command("Enter Full Screen", "toggleFullScreen:", "f", [.command, .control])
  let window = bar.submenu("Window")
  window.command("Close", "performClose:", "w")
  window.command("Minimize", "performMiniaturize:", "m")
  window.command("Zoom", "performZoom:")
  window.addItem(.separator())
  window.command("Bring All to Front", "arrangeInFront:")
  app.windowsMenu = window
}

// FlutterAppDelegate's nib outlets are weak. Keep the delegate and window alive for app.run().
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
installMenus(app, delegate: delegate)

let window = DesktopDropWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable],
                               backing: .buffered, defer: false)
window.isReleasedWhenClosed = false
delegate.mainFlutterWindow = window
let controller = FlutterViewController()
let frame = window.frame
window.contentViewController = controller
window.setFrame(frame, display: false)
window.center()
RegisterGeneratedPlugins(registry: controller)
window.makeKeyAndOrderFront(nil)
if #available(macOS 14.0, *) {
  app.activate()
} else {
  app.activate(ignoringOtherApps: true)
}
app.run()
