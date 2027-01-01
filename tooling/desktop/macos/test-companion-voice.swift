// Headless host test. Use the real Flutter codec and channel but never output audio.
// F="$(dirname "$(command -v flutter)")/cache/artifacts/engine/darwin-x64/FlutterMacOS.xcframework/macos-arm64_x86_64"
// swiftc -swift-version 6 -F "$F" -Xlinker -rpath -Xlinker "$F" app/ios/Runner/IOSCompanionVoice.swift \
//   tooling/desktop/macos/test-companion-voice.swift -o /tmp/test-companion-voice && /tmp/test-companion-voice
import AVFoundation
import FlutterMacOS

private final class Messenger: NSObject, FlutterBinaryMessenger {
  let codec = FlutterStandardMethodCodec.sharedInstance()
  var handler: FlutterBinaryMessageHandler?
  var events: [String] = []

  func setMessageHandlerOnChannel(_ channel: String,
      binaryMessageHandler handler: FlutterBinaryMessageHandler?) -> FlutterBinaryMessengerConnection {
    precondition(channel == "dsh/companion_voice")
    self.handler = handler
    return 1
  }
  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) { handler = nil }
  func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply?) {
    send(onChannel: channel, message: message)
  }
  func send(onChannel channel: String, message: Data?) {
    precondition(channel == "dsh/companion_voice")
    let call = codec.decodeMethodCall(message!)
    precondition(call.method == "event")
    let args = call.arguments as! [String: Any]
    events.append((args["id"] as! String) + "/" + (args["type"] as! String))
  }
  func call(_ method: String, _ args: [String: Any] = [:], reply: @escaping (Bool?) -> Void) {
    let message = codec.encode(FlutterMethodCall(methodName: method, arguments: args))
    handler!(message) { [self] bytes in reply(codec.decodeEnvelope(bytes!) as? Bool) }
  }
}

@MainActor private final class Speech: IOSCompanionSpeechOutput {
  var onEvent: ((AVSpeechUtterance, IOSCompanionSpeechEvent) -> Void)?
  func voiceIdentifier(language: String) -> String? { language == "zh-CN" ? "zh" : nil }
  func utterance(text: String, voice: String, rate: Float, pitch: Float) -> AVSpeechUtterance? {
    AVSpeechUtterance(string: text)
  }
  func speak(_ utterance: AVSpeechUtterance) { onEvent?(utterance, .start) }
  func stop() {}
}

@MainActor private final class Clip: IOSCompanionClip {
  nonisolated let duration = 1.0
  var onEnd: ((IOSCompanionClip, IOSCompanionClipEnd) -> Void)?
  func play() -> Bool { true }
  func stop() {}
}

@MainActor private final class Loader: IOSCompanionClipLoading {
  var finish: ((Result<IOSCompanionClip, Error>) -> Void)?
  func load(id: String, path: String, cancellation: IOSCompanionVoiceCancellation,
            completion: @escaping @MainActor (Result<IOSCompanionClip, Error>) -> Void) {
    finish = completion
  }
}

@main
private enum TestCompanionVoice {
  @MainActor static func main() {
    let caches = NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first!
    precondition(IOSCompanionFileLoader.appCachesPath(bundleID: "test.app") == caches + "/test.app")
    let messenger = Messenger(), loader = Loader()
    let engine = IOSCompanionVoiceEngine(speech: Speech(), loader: loader, audio: IOSCompanionAudioLease(), now: { 0 })
    let voice = IOSCompanionVoice(messenger: messenger, engine: engine)
    var replies: [Bool?] = []
    func save(_ accepted: Bool?) { replies.append(accepted) }

    messenger.call("ready", ["language": "zh-CN"], reply: save)
    messenger.call("speak", ["id": "a", "text": "测试"], reply: save)
    messenger.call("speak", ["id": "b", "text": "继续"], reply: save)
    messenger.call("stop", reply: save)
    precondition(replies == [true, true, true, nil])
    precondition(messenger.events == ["a/start", "a/stopped", "b/stopped"])
    let clip = Clip()
    messenger.call("play", ["id": "c", "path": "/cache/companion-voice-c.mp3"], reply: save)
    precondition(replies.count == 4)
    loader.finish?(.success(clip))
    clip.onEnd?(clip, .done)
    precondition(messenger.events.suffix(2) == ["c/start", "c/done"])

    messenger.call("play", ["id": "d", "path": "/cache/companion-voice-d.mp3"], reply: save)
    messenger.call("stop", reply: save)
    loader.finish?(.success(clip))
    precondition(replies.suffix(3) == [true, false, nil])
    precondition(messenger.events.count == 5 && !engine.hasWork)
    voice.dispose()
    precondition(messenger.handler == nil)
  }
}
