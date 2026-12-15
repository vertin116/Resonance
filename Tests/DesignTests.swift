import XCTest
import SwiftUI
@testable import Resonance

final class DesignTests: XCTestCase {
    func testCoverBounds() {
        for (w,h) in [(320.0,548.0),(375,667),(430,850),(956,390)] {
            let small = ResonanceDesign.cover(width:w,height:h,immersive:false)
            let large = ResonanceDesign.cover(width:w,height:h,immersive:true)
            XCTAssertGreaterThan(small,160)
            XCTAssertGreaterThanOrEqual(large,small)
            XCTAssertLessThanOrEqual(large + 2 * ResonanceDesign.margin(w),w)
        }
    }

    func testDragDirection() {
        XCTAssertFalse(ResonanceDesign.skip(CGSize(width:60,height:1)))
        XCTAssertFalse(ResonanceDesign.skip(CGSize(width:88,height:60)))
        XCTAssertTrue(ResonanceDesign.skip(CGSize(width:-102,height:9)))
    }

    func testLayoutPersistenceAndIsolation() throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:key))
        defer { defaults.removePersistentDomain(forName:key) }
        defaults.set(0.13,forKey:"lyOffset")
        StageLayout.disc.apply(to:defaults)
        StageLayout.last.apply(to:defaults)
        XCTAssertTrue(UserDefaults(suiteName:key)!.bool(forKey:"vinyl"))
        StageLayout.text.apply(to:defaults)
        XCTAssertFalse(defaults.bool(forKey:"vinyl"))
        XCTAssertTrue(defaults.bool(forKey:"showLyrics"))
        StageLayout.large.apply(to:defaults)
        XCTAssertTrue(defaults.bool(forKey:"largeCover"))
        XCTAssertFalse(defaults.bool(forKey:"showLyrics"))
        XCTAssertEqual(defaults.double(forKey:"lyOffset"),0.13)
        XCTAssertEqual(Appearance.black.colorScheme,.dark)
        XCTAssertNil(Appearance.artwork.colorScheme)
    }

    func testSearchBoundedAndDeduplicated() {
        var text = ""
        for i in 0...20 { text = SearchMarks.history("曲\(i)",previous:text) }
        XCTAssertEqual(text.components(separatedBy:"\n").count,6)
        XCTAssertEqual(SearchMarks.history(" 曲20 ",previous:text),text)
        XCTAssertEqual(SearchMarks.history("   ",previous:text),text)
        XCTAssertTrue(SearchMarks.history("小夜曲",previous:text).hasPrefix("小夜曲\n"))
    }

    func testVisualPreferencesLeaveFrequencyResponseUnchanged() {
        var eq = Equalizer()
        eq.gains[4] = 4
        let old = eq.curve(48000)
        for mode in BackdropMode.allCases {
            XCTAssertEqual(BackdropMode(rawValue:mode.rawValue),mode)
            XCTAssertEqual(eq.curve(48000),old)
        }
    }

    @MainActor func testDarkLargeTypeLayout() {
        for width in [320.0,440.0] {
            let view = Text("很长的歌名 · A long local track").font(ResonanceDesign.title)
                .frame(minHeight:ResonanceDesign.hit)
                .modifier(FloatingSurface())
                .environment(\.dynamicTypeSize,.accessibility3)
                .environment(\.colorScheme,.dark)
            let host = UIHostingController(rootView:view)
            let size = host.sizeThatFits(in:CGSize(width:width,height:900))
            XCTAssertGreaterThanOrEqual(size.height,44)
            XCTAssertLessThanOrEqual(size.width,width+1)
        }
    }
}
