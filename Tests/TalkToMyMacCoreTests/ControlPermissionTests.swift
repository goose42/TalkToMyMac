import XCTest
@testable import TalkToMyMacCore

final class ControlPermissionTests: XCTestCase {
    private func permission(_ major: Int, _ minor: Int, _ patch: Int = 0) -> ControlPermission {
        ControlPermission(macOS: OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch))
    }

    func testBefore27_3UsesAccessibility() {
        for version in [permission(26, 0), permission(26, 9), permission(27, 0, 1), permission(27, 2, 9)] {
            XCTAssertEqual(version, .accessibility)
        }
    }

    func testFrom27_3UsesProtectionOverride() {
        for version in [permission(27, 3), permission(27, 3, 1), permission(27, 4), permission(28, 0)] {
            XCTAssertEqual(version, .protectionOverride)
        }
    }

    func testNamesMatchSystemSettings() {
        XCTAssertEqual(ControlPermission.accessibility.settingName, "Accessibility")
        XCTAssertEqual(ControlPermission.protectionOverride.settingName, "System & App Protection Override")
    }

    func testPathLeadsToTheSetting() {
        XCTAssertEqual(ControlPermission.accessibility.settingsPath, "Privacy & Security → Accessibility")
        XCTAssertEqual(ControlPermission.protectionOverride.settingsPath,
                       "Privacy & Security → System & App Protection Override")
    }

    func testOverrideInstructionsCoverAnAppMissingFromTheList() {
        let text = ControlPermission.protectionOverride.instructions
        XCTAssertTrue(text.contains("System & App Protection Override"))
        XCTAssertTrue(text.contains("isn’t listed"))
        XCTAssertTrue(text.contains("Override System Protections"))
        XCTAssertFalse(text.contains("Accessibility"))
    }

    func testAccessibilityInstructionsDontMentionTheNewSetting() {
        let text = ControlPermission.accessibility.instructions
        XCTAssertTrue(text.contains("Privacy & Security → Accessibility"))
        XCTAssertFalse(text.contains("Override"))
    }
}
