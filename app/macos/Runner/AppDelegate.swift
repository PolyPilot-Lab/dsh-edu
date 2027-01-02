import Cocoa
@preconcurrency import FlutterMacOS

#if !DSH_CLT
@main
#endif
final class AppDelegate: FlutterAppDelegate {
  private var companionVoice: IOSCompanionVoice?

  override func applicationWillFinishLaunching(_ notification: Notification) {
    super.applicationWillFinishLaunching(notification)
    if let controller = mainFlutterWindow?.contentViewController as? FlutterViewController {
      companionVoice = IOSCompanionVoice(messenger: controller.engine.binaryMessenger)
      (mainFlutterWindow as? DesktopDropWindow)?.attachDesktopDrop(
        messenger: controller.engine.binaryMessenger
      )
    }
    guard let bar = NSApp.mainMenu else { return }
    let menu = NSMenu(title: "联动")
    let index = bar.items.firstIndex { $0.submenu === NSApp.windowsMenu } ?? bar.items.count
    bar.insertItem(withTitle: menu.title, action: nil, keyEquivalent: "", at: index).submenu = menu
    menu.addItem(withTitle: "打开 ChatGPT", action: #selector(openChatGPT), keyEquivalent: "").target = self
    menu.addItem(withTitle: "打开 Skydive", action: #selector(openSkydive), keyEquivalent: "").target = self
    menu.addItem(.separator())
    menu.addItem(withTitle: "复制任务并切换到 Skydive…", action: #selector(copyTask), keyEquivalent: "").target = self
  }

  override func applicationWillTerminate(_ notification: Notification) {
    companionVoice?.dispose()
    (mainFlutterWindow as? DesktopDropWindow)?.detachDesktopDrop()
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    guard let window = mainFlutterWindow else { return true }
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    return false
  }
}

@MainActor
private extension AppDelegate {
  @objc func openChatGPT() {
    launch(URL(fileURLWithPath: "/Applications/ChatGPT.app"), id: "com.openai.codex")
  }

  @objc func openSkydive() {
    launch(skydive, id: "com.openai.sky.dive")
  }

  var skydive: URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/skydive/Skydive.app")
  }

  @objc func copyTask() {
    let alert = NSAlert()
    alert.messageText = "复制任务并切换到 Skydive"
    alert.informativeText = "输入任务。确认后将替换剪贴板内容，请在 Skydive 中按 ⌘V 粘贴，核对后手动发送。"
    let scroll = NSTextView.scrollableTextView()
    scroll.frame.size = NSSize(width: 420, height: 108)
    let editor = scroll.documentView as! NSTextView
    editor.isRichText = false
    editor.font = .systemFont(ofSize: 14)
    editor.textContainerInset = NSSize(width: 4, height: 6)
    alert.accessoryView = scroll
    alert.window.initialFirstResponder = editor
    alert.addButton(withTitle: "复制并切换")
    alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    guard !editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      Self.warn("任务内容为空", "剪贴板内容未更改。")
      return
    }
    launch(skydive, id: "com.openai.sky.dive", task: editor.string)
  }

  func launch(_ url: URL, id: String, task: String? = nil) {
    let name = url.deletingPathExtension().lastPathComponent
    guard Bundle(url: url)?.bundleIdentifier == id else {
      Self.warn("无法打开 \(name)", "请检查应用是否已安装在 \(url.path)，且应用标识为 \(id)。")
      return
    }
    if let task {
      let board = NSPasteboard.general
      board.clearContents()
      guard board.setString(task, forType: .string) else {
        Self.warn("无法复制任务", "写入剪贴板失败，请重试。")
        return
      }
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
      guard let error else { return }
      DispatchQueue.main.async {
        Self.warn("无法打开 \(name)", error.localizedDescription)
      }
    }
  }

  static func warn(_ title: String, _ detail: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.addButton(withTitle: "好")
    alert.runModal()
  }
}

/// Shared AppKit window base for both Xcode (`MainFlutterWindow`) and CLT
/// (`tooling/desktop/macos/clt/main.swift`) builds, forwarding Finder file drags
/// onto the `dsh/desktop_drop` channel with logical Flutter viewport coordinates.
///
/// Drag registration starts disabled so non-EDU builds (`DSH_EDU_EDITION=false`)
/// and non-drop screens never advertise or swallow OS file drags; Dart enables
/// it via `setEnabled` only while an active foreground drop zone is mounted.
class DesktopDropWindow: NSWindow {
  private var desktopDropChannel: FlutterMethodChannel?
  private var desktopDropEnabled = false
  private var dragHasFileURLs = false

  func attachDesktopDrop(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "dsh/desktop_drop",
      binaryMessenger: messenger
    )
    desktopDropChannel = channel
    setDesktopDropEnabled(false)
    channel.setMethodCallHandler { [weak self] call, result in
      MainActor.assumeIsolated {
        guard let self else {
          result(false)
          return
        }
        switch call.method {
        case "setEnabled":
          let enabled: Bool
          if let args = call.arguments as? [String: Any], let value = args["enabled"] as? Bool {
            enabled = value
          } else if let value = call.arguments as? Bool {
            enabled = value
          } else {
            enabled = false
          }
          self.setDesktopDropEnabled(enabled)
          result(true)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }

  func detachDesktopDrop() {
    desktopDropChannel?.setMethodCallHandler(nil)
    desktopDropChannel = nil
    setDesktopDropEnabled(false)
  }

  private func setDesktopDropEnabled(_ enabled: Bool) {
    desktopDropEnabled = enabled
    dragHasFileURLs = false
    if enabled {
      registerForDraggedTypes([.fileURL])
    } else {
      unregisterDraggedTypes()
    }
  }

  private func extractFilePaths(from sender: NSDraggingInfo) -> [String] {
    let objects = sender.draggingPasteboard.readObjects(
      forClasses: [NSURL.self],
      options: [.urlReadingFileURLsOnly: true]
    ) as? [URL] ?? []
    return objects.filter { $0.isFileURL }.map { $0.path }
  }

  private func flutterPoint(from sender: NSDraggingInfo) -> NSPoint {
    guard let view = contentView else { return sender.draggingLocation }
    let local = view.convert(sender.draggingLocation, from: nil)
    let y = view.isFlipped ? local.y : (view.bounds.height - local.y)
    return NSPoint(x: local.x, y: y)
  }

  private func sendDropEvent(_ method: String, sender: NSDraggingInfo?, includePaths: Bool) {
    guard let channel = desktopDropChannel else { return }
    var payload: [String: Any] = [:]
    if let sender {
      let point = flutterPoint(from: sender)
      payload["x"] = Double(point.x)
      payload["y"] = Double(point.y)
      if includePaths {
        payload["paths"] = extractFilePaths(from: sender)
      }
    }
    channel.invokeMethod(method, arguments: payload)
  }

  @objc func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard desktopDropEnabled else { return [] }
    dragHasFileURLs = !extractFilePaths(from: sender).isEmpty
    guard dragHasFileURLs else { return [] }
    sendDropEvent("entered", sender: sender, includePaths: false)
    return .copy
  }

  @objc func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard desktopDropEnabled, dragHasFileURLs else { return [] }
    sendDropEvent("updated", sender: sender, includePaths: false)
    return .copy
  }

  @objc func draggingExited(_ sender: NSDraggingInfo?) {
    let hadFiles = dragHasFileURLs
    dragHasFileURLs = false
    guard desktopDropEnabled, hadFiles else { return }
    sendDropEvent("exited", sender: sender, includePaths: false)
  }

  @objc func draggingEnded(_ sender: NSDraggingInfo) {
    dragHasFileURLs = false
  }

  @objc func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    defer { dragHasFileURLs = false }
    guard desktopDropEnabled else { return false }
    let paths = extractFilePaths(from: sender)
    guard !paths.isEmpty else { return false }
    sendDropEvent("dropped", sender: sender, includePaths: true)
    return true
  }
}
