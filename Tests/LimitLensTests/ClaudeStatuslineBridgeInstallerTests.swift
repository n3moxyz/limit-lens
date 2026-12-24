import Foundation
import Testing
@testable import LimitLens

@Suite("Claude statusline bridge installer")
struct ClaudeStatuslineBridgeInstallerTests {
    @Test("Invalid settings stop the install and change nothing", arguments: ["{ not json", "[]", ""])
    func keepsInvalidSettings(contents: String) throws {
        let home = try temporaryHome(settings: contents)
        defer { try? FileManager.default.removeItem(at: home) }
        let claude = home.appendingPathComponent(".claude")
        let original = claude.appendingPathComponent("limit-lens-statusline-original-command")
        try "saved-command\n".write(to: original, atomically: true, encoding: .utf8)

        #expect(throws: ClaudeStatuslineBridgeError.self) {
            try ClaudeStatuslineBridgeInstaller(homeDirectory: home).install()
        }

        #expect(try String(contentsOf: claude.appendingPathComponent("settings.json"), encoding: .utf8) == contents)
        #expect(try String(contentsOf: original, encoding: .utf8) == "saved-command\n")
        #expect(!FileManager.default.fileExists(
            atPath: claude.appendingPathComponent("limit-lens-statusline-bridge.sh").path
        ))
    }

    @Test("Valid settings keep other keys and save the original command")
    func installsIntoValidSettings() throws {
        let home = try temporaryHome(
            settings: #"{"model":"keep-me","statusLine":{"type":"command","command":"my-status"}}"#
        )
        defer { try? FileManager.default.removeItem(at: home) }
        let claude = home.appendingPathComponent(".claude")
        let installer = ClaudeStatuslineBridgeInstaller(homeDirectory: home)

        try installer.install()

        let data = try Data(contentsOf: claude.appendingPathComponent("settings.json"))
        let settings = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let original = claude.appendingPathComponent("limit-lens-statusline-original-command")
        #expect(settings["model"] as? String == "keep-me")
        #expect(try String(contentsOf: original, encoding: .utf8) == "my-status\n")
        #expect(installer.isInstalled)
    }

    private func temporaryHome(settings: String) throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let claude = home.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try settings.write(to: claude.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        return home
    }
}
