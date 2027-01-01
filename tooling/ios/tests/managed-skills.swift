// swiftc app/ios/Runner/EngineSkills.swift tooling/ios/tests/managed-skills.swift -o /tmp/managed-skills
import Foundation

@main
enum ManagedSkillsTest {
  struct Manifest: Decodable { let files: [String: String] }

  static func main() throws {
    let fs = FileManager.default
    let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fs.removeItem(at: root) }
    let home = root.appendingPathComponent("root/.dsh")
    try fs.createDirectory(at: home, withIntermediateDirectories: true)
    let queue = DispatchQueue(label: "test.skills")
    let engine = EngineSkills(guestRoot: root, queue: queue) { _, _ in true }
    let owner = engine.attachOwner()
    engine.ready(runtimeGeneration: 1, token: "fixture")
    for name in ["dsh-edu", "dsh-go-visual"] {
      let assets = URL(fileURLWithPath: "app/assets/skills").appendingPathComponent(name)
      let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: assets.appendingPathComponent("manifest.json")))
      var bundle: [String: String] = [:]
      for (file, target) in manifest.files {
        bundle[target] = try String(contentsOf: assets.appendingPathComponent(file), encoding: .utf8)
      }
      let done = DispatchSemaphore(value: 0)
      let request: [String: Any] = [
        "requestId": name, "expectedRoot": root.path, "expectedToken": "fixture",
        "expectedGeneration": 1, "name": name, "files": bundle,
      ]
      queue.sync {
        engine.install(owner: owner, arguments: request) { response in
          precondition(response["current"] as? Bool == true && response["result"] as? String == "installed", name)
          done.signal()
        }
      }
      precondition(done.wait(timeout: .now() + 10) == .success)
      for (target, text) in bundle {
        let data = try Data(contentsOf: home.appendingPathComponent("skills/\(name)/\(target)"))
        precondition(data == Data(text.utf8), target)
      }
    }
  }
}
