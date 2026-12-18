import XCTest
import SwiftUI
import UIKit
@testable import Resonance

final class ResonanceTests: XCTestCase {
    func testAppearanceMatchesSystemPreference() {
        XCTAssertNil(Appearance.system.colorScheme)
        XCTAssertEqual(Appearance.light.colorScheme, .light)
        XCTAssertEqual(Appearance.dark.colorScheme, .dark)
    }

    func testAppearanceStorageCompatibility() {
        XCTAssertEqual(Appearance.storageKey, "appearance.v1")
        XCTAssertEqual(Appearance.allCases.map(\.rawValue), ["system", "light", "dark", "black", "artwork"])
        for option in Appearance.allCases {
            XCTAssertEqual(Appearance(rawValue: option.rawValue), option)
        }
    }

    @MainActor
    func testApplicationHostAndResources() throws {
        let host = Bundle.main
        XCTAssertEqual(host.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, "共鸣")
        XCTAssertNotNil(UIColor(named: "AccentColor", in: host, compatibleWith: nil))
        XCTAssertEqual(host.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String], ["audio","processing"])
        XCTAssertEqual(host.object(forInfoDictionaryKey:"BGTaskSchedulerPermittedIdentifiers") as? [String],["dev.example.Resonance.import"])
    }
}
