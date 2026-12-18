import XCTest

final class ResonanceUITests: XCTestCase {
    @MainActor
    func testLyrics() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TEST_FOLDER"] = UUID().uuidString
        app.launchArguments = ["--test-library", "-AppleLanguages", "(zh-Hans)"]
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 12), id)
            button.tap()
        }
        func open() {
            app.launch()
            XCTAssertTrue(app.buttons["song-Studio"].firstMatch.waitForExistence(timeout: 30))
            tap("open-library")
            tap("song-Studio")
            tap("expand-player")
            tap("lyrics-mode")
        }
        open()
        capture("LyricsLight")
        Thread.sleep(forTimeInterval: 2.2)
        capture("WordSync")
        tap("pause-track")
        let verse = app.descendants(matching: .any)["verse-2"].firstMatch
        XCTAssertTrue(verse.waitForExistence(timeout: 8))
        verse.tap()
        capture("LongBilingual")
        tap("play-track")
        Thread.sleep(forTimeInterval: 1.5)
        tap("pause-track")
        tap("manage-lyrics")
        capture("LocalLyrics")
        tap("edit-lyrics")
        capture("LyricsEditor")
        tap("cancel-lyrics")
        tap("close-lyrics")
        tap("find-lyrics")
        capture("LyricsSearch")
        tap("search-hits")
        tap("candidate")
        capture("LyricsPreview")
        tap("close-preview")
        tap("close-match")
        tap("more-song")
        tap("match-song")
        tap("search-hits")
        capture("MetadataSearch")
        tap("candidate")
        capture("CoverChoice")
        tap("close-preview")
        tap("close-match")
        tap("next-track")
        capture("LineSync")
        tap("next-track")
        capture("LyricsEmpty")
        tap("collapse")
        app.tabBars.buttons.element(boundBy: 3).tap()
        app.descendants(matching: .any)["batch"].firstMatch.tap()
        tap("batch-scan")
        capture("Batch")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.descendants(matching: .any)["lyric-settings"].firstMatch.tap()
        capture("LyricsSettings")
        app.terminate()
        app.launchArguments += ["--night","--mock-timeout"]
        open()
        capture("LyricsDark")
        tap("find-lyrics")
        tap("search-hits")
        XCTAssertTrue(app.descendants(matching: .any)["search-message"].firstMatch.waitForExistence(timeout: 8))
        capture("NetworkTimeout")
        tap("close-match")
        tap("manage-lyrics")
        tap("choose-local")
        Thread.sleep(forTimeInterval: 1)
        capture("FilePicker")
        app.terminate()
    }

    @MainActor
    func testLibraryAndPlayer() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TEST_FOLDER"] = UUID().uuidString
        app.launchArguments = ["--test-library", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        let featured = app.buttons["song-Studio"].firstMatch
        XCTAssertTrue(featured.waitForExistence(timeout: 30))
        capture("HomeLight")
        let library = app.buttons["open-library"]
        XCTAssertTrue(library.waitForExistence(timeout: 20))
        library.tap()
        let song = app.buttons["song-Studio"].firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 10))
        capture("Library")
        song.tap()
        let expand = app.buttons["expand-player"]
        XCTAssertTrue(expand.waitForExistence(timeout: 10))
        capture("MiniPlayer")
        expand.tap()
        let pause = app.buttons["pause-track"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 10))
        pause.tap()
        XCTAssertTrue(app.buttons["play-track"].firstMatch.waitForExistence(timeout: 8))
        let style = app.buttons["style"].firstMatch
        XCTAssertTrue(style.waitForExistence(timeout: 10))
        if style.label.contains("黑胶") { style.tap() }
        capture("PlayerLight")
        style.tap()
        capture("VinylLight")
        app.buttons["queue"].firstMatch.tap()
        let close = app.buttons["close-queue"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        capture("Queue")
        let mode = app.descendants(matching:.any)["queue-mode"].firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout:10))
        mode.tap()
        let loop = app.descendants(matching:.any)["列表循环"].firstMatch
        XCTAssertTrue(loop.waitForExistence(timeout:12))
        capture("QueueModes")
        loop.tap()
        close.tap()
        app.buttons["collapse"].firstMatch.tap()
        let lists = app.descendants(matching: .any)["playlists"].firstMatch
        XCTAssertTrue(lists.waitForExistence(timeout: 10))
        lists.tap()
        let entry = app.descendants(matching: .any)["playlist-落日与远行"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        capture("Playlist")
        app.tabBars.buttons.element(boundBy: 2).tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("Mira\n")
        XCTAssertTrue(app.buttons["song-A Letter from the Other Side of the Ocean"].firstMatch.waitForExistence(timeout: 10))
        capture("Search")
        app.terminate()
        app.launchArguments.append("--night")
        app.launch()
        XCTAssertTrue(expand.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["play-track"].firstMatch.waitForExistence(timeout: 8))
        capture("HomeDark")
        expand.tap()
        XCTAssertTrue(style.waitForExistence(timeout: 10))
        capture("VinylDark")
        style.tap()
        capture("PlayerDark")
        app.buttons["next-track"].firstMatch.tap()
        XCTAssertTrue(app.buttons["pause-track"].firstMatch.waitForExistence(timeout: 10))
        capture("CoolCover")
        style.tap()
        capture("VinylPlaying")
        app.buttons["pause-track"].firstMatch.tap()
        capture("VinylPaused")
        Thread.sleep(forTimeInterval: 1)
        app.buttons["play-track"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 2)
        capture("VinylResumed")
        app.buttons["pause-track"].firstMatch.tap()
        app.buttons["more-song"].firstMatch.tap()
        let edit = app.buttons["edit-song"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 6))
        edit.tap()
        let cancel = app.buttons["cancel-edit"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        capture("MetadataEditor")
        cancel.tap()
        style.tap()
        for _ in 0..<4 { app.buttons["next-track"].firstMatch.tap() }
        XCTAssertTrue(app.staticTexts["Tape 07"].firstMatch.waitForExistence(timeout: 8))
        app.buttons["pause-track"].firstMatch.tap()
        capture("DefaultArtwork")
        app.buttons["collapse"].firstMatch.tap()
        app.tabBars.buttons.element(boundBy: 3).tap()
        let scan = app.descendants(matching: .any)["scan-library"].firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout: 10))
        if scan.frame.maxY >= expand.frame.minY - 12 { app.swipeUp() }
        capture("ScanEntry")
        scan.tap()
        XCTAssertTrue(app.buttons["scan-all"].firstMatch.waitForExistence(timeout: 8))
        capture("ScanLibrary")
    }

    @MainActor func testBilingualLyrics() {
        continueAfterFailure = false
        let app = XCUIApplication()
        func open(_ mode: String, night: Bool = false, reuse: Bool = false) {
            if !reuse { app.launchEnvironment["TEST_FOLDER"] = UUID().uuidString }
            app.launchArguments = ["--test-library","--bilingual",mode,"-AppleLanguages","(zh-Hans)",
                                   "-lyTranslation","YES","-lyMachine","YES","-lyAutomatic","NO"]
            if night { app.launchArguments.append("--night") }
            app.launch()
            XCTAssertTrue(app.buttons["song-Studio"].firstMatch.waitForExistence(timeout:30))
            tap("open-library")
            tap("song-Studio")
            tap("expand-player")
            tap("pause-track")
            wait("play-track")
            showLyrics(app)
            wait("translate-toggle")
        }
        func wait(_ id: String) {
            XCTAssertTrue(app.descendants(matching:.any)[id].firstMatch.waitForExistence(timeout:12),id)
        }
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:12),id)
            button.tap()
        }
        open("--simulate-translation")
        capture("EnglishOriginal")
        tap("translate-toggle")
        capture("TranslationPanel")
        tap("start-translation")
        wait("translation-progress")
        capture("TranslationProgress")
        wait("translation-origin")
        capture("BilingualLongLight")
        let long = app.descendants(matching:.any)["verse-1"].firstMatch
        let next = app.descendants(matching:.any)["verse-2"].firstMatch
        XCTAssertTrue(long.waitForExistence(timeout:5))
        XCTAssertTrue(next.waitForExistence(timeout:5))
        XCTAssertTrue(long.label.contains("旧码头"))
        XCTAssertGreaterThan(long.frame.height,85)
        XCTAssertLessThanOrEqual(long.frame.maxY,next.frame.minY + 1)
        tap("translate-toggle")
        capture("TranslationHidden")
        tap("translate-toggle")
        app.terminate()
        open("--no-translation-service",night:true,reuse:true)
        wait("translation-origin")
        XCTAssertTrue(app.descendants(matching:.any)["verse-0"].firstMatch.label.contains("月光"))
        capture("CachedBilingualDark")
        tap("next-track")
        wait("translation-origin")
        capture("JapaneseChinese")
        app.terminate()
        for (mode,name) in [("--missing-model","LanguageDownload"),("--translation-failure","TranslationFailed")] {
            open(mode)
            tap("translate-toggle")
            tap("start-translation")
            wait("translation-error")
            tap("translation-error")
            wait("translation-reason")
            if mode == "--missing-model" { wait("download-translation") }
            capture(name)
            app.terminate()
        }
    }

    @MainActor func testSoundCenter() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--test-library","--sound-demo","--night","-AppleLanguages","(zh-Hans)"]
        app.launch()
        func press(_ id: String) {
            let item = app.descendants(matching:.any)[id].firstMatch
            let mini = app.buttons["expand-player"].firstMatch
            if ["scan-gain","signal-chain","transitions","sleep","loudness","presets"].contains(id) {
                if !item.waitForExistence(timeout:4) || !item.isHittable || (mini.exists && item.frame.maxY > mini.frame.minY) {
                    app.swipeUp()
                }
            }
            XCTAssertTrue(item.waitForExistence(timeout:20),id)
            if !item.isHittable { app.swipeUp() }
            item.tap()
        }
        func back() { app.navigationBars.buttons.element(boundBy:0).tap() }
        XCTAssertTrue(app.buttons["song-Studio"].firstMatch.waitForExistence(timeout:40))
        for id in ["open-library","song-Studio","expand-player","more-song","song-info"] { press(id) }
        capture("AudioInfo")
        press("done-info")
        press("collapse")
        app.tabBars.buttons.element(boundBy:3).tap()
        press("sound-center")
        capture("SoundCenter")
        press("presets")
        capture("Presets")
        press("preset-Pop")
        back()
        press("equalizer")
        capture("GraphicEQ")
        app.buttons["参数 EQ"].firstMatch.tap()
        capture("Parametric")
        app.buttons["10 段"].firstMatch.tap()
        back()
        press("loudness")
        press("scan-gain")
        Thread.sleep(forTimeInterval:3)
        capture("ReplayGain")
        back()
        press("spectrum")
        Thread.sleep(forTimeInterval:1)
        capture("Spectrum")
        for (style,name) in [("波形","Waveform"),("曲线","Curve"),("镜像","Mirror"),("电平","Meters")] {
            app.buttons[style].firstMatch.tap()
            capture(name)
        }
        back()
        for (id,name) in [("signal-chain","SignalChain"),("transitions","Transitions"),("sleep","SleepTimer")] {
            press(id)
            capture(name)
            back()
        }
        app.terminate()
    }

    @MainActor private func showLyrics(_ app: XCUIApplication) {
        let toggle = app.buttons["lyrics-mode"].firstMatch
        let manage = app.buttons["manage-lyrics"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        if !manage.exists {
            toggle.tap()
            // During the cover zoom an early tap can be swallowed. Never toggle
            // back if the player already shows the return action.
            if !manage.waitForExistence(timeout: 5), toggle.label == "歌词", toggle.isHittable {
                toggle.tap()
            }
        }
        XCTAssertTrue(manage.waitForExistence(timeout: 25), "Lyrics management must be visible")
    }

    @MainActor func testCalibration() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--test-library","--motion-demo","--sync-demo","-AppleLanguages","(zh-Hans)"]
        app.launch()
        func press(_ name: String) {
            let e = app.descendants(matching:.any)[name].firstMatch
            XCTAssertTrue(e.waitForExistence(timeout:25),name)
            if !e.isHittable { app.swipeUp() }
            e.tap()
        }
        XCTAssertTrue(app.buttons["song-Studio"].firstMatch.waitForExistence(timeout:35))
        for id in ["open-library","song-Studio","expand-player"] { press(id) }
        showLyrics(app)
        for id in ["manage-lyrics","sync-panel","early-0.5"] { press(id) }
        capture("Advance")
        print("SYNC_REFRESH",app.staticTexts["sync-meter"].firstMatch.label)
        press("late-0.5")
        press("late-0.1")
        capture("Delay")
        press("sync-forward")
        press("sync-rewind")
        app.buttons["双点"].firstMatch.tap()
        press("fit-sync")
        capture("Anchors")
        press("save-sync")
        press("close-lyrics")
        capture("Calibrated")
        let stats = app.buttons["transition-stats"].firstMatch
        XCTAssertTrue(stats.waitForExistence(timeout:10))
        stats.tap()
        print("SYNC_START",stats.label)
        Thread.sleep(forTimeInterval:62)
        capture("Continuous")
        let report = stats.label
        print("SYNC_END",report)
        XCTAssertTrue(report.hasPrefix("n ") && report.contains("p95"), report)
        app.terminate()
    }

    @MainActor func testMotionAndManagement() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TEST_FOLDER"] = UUID().uuidString
        app.launchArguments = ["--test-library","--motion-demo","-AppleLanguages","(zh-Hans)","-lyWord","YES","-lyEstimate","YES","-lyTranslation","YES"]
        func tap(_ id: String) {
            let element = app.descendants(matching:.any)[id].firstMatch
            XCTAssertTrue(element.waitForExistence(timeout:15),id)
            if !element.isHittable { app.swipeUp() }
            element.tap()
        }
        func back() {
            let button = app.navigationBars.buttons.element(boundBy:0)
            XCTAssertTrue(button.waitForExistence(timeout:10))
            button.tap()
        }
        app.launch()
        XCTAssertTrue(app.buttons["song-Studio"].firstMatch.waitForExistence(timeout:30))
        tap("open-library")
        tap("song-Studio")
        tap("expand-player")
        showLyrics(app)
        capture("PreciseBilingual")
        XCTAssertEqual(app.staticTexts["sync-mode"].firstMatch.label,"真实逐字")
        for name in ["流光","动感","极简"] {
            tap("lyric-theme")
            let item = app.buttons[name].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout:8))
            item.tap()
            Thread.sleep(forTimeInterval:1.5)
            capture(name == "流光" ? "Glow" : name == "动感" ? "Wave" : "Minimal")
        }
        tap("pause-track")
        capture("FrozenWords")
        Thread.sleep(forTimeInterval:1.2)
        capture("StillPaused")
        tap("play-track")
        Thread.sleep(forTimeInterval:1)
        tap("next-track")
        capture("Estimated")
        let sync = app.staticTexts["sync-mode"].firstMatch
        XCTAssertTrue(sync.waitForExistence(timeout:5))
        XCTAssertEqual(sync.label,"估算逐字效果")
        tap("next-track")
        tap("collapse")
        app.tabBars.buttons.element(boundBy:3).tap()
        for (id,name) in [("animation-settings","AnimationSettings"),("smart","SmartLibrary"),("space","Storage"),("import-desk","ImportDesk"),("backup","Backup"),("transfer","Transfer")] {
            let row = app.descendants(matching:.any)[id].firstMatch
            let mini = app.buttons["expand-player"].firstMatch
            XCTAssertTrue(mini.waitForExistence(timeout:15))
            // Form rows can be exposed to accessibility under the mini player.
            if !row.exists || row.frame.maxY >= mini.frame.minY - 12 {
                app.swipeUp()
            }
            XCTAssertTrue(row.waitForExistence(timeout:15), id)
            XCTAssertLessThan(row.frame.midY,mini.frame.minY, id)
            row.tap()
            XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout:15), id)
            capture(name)
            if id == "import-desk" {
                tap("sample-zip")
                Thread.sleep(forTimeInterval:2)
                capture("ImportZIP")
            }
            if id == "backup" {
                tap("light-backup")
                tap("preview-sample")
                let preview = app.staticTexts["backup-type"].firstMatch
                XCTAssertTrue(preview.waitForExistence(timeout:15),app.staticTexts["archive-status"].firstMatch.label)
                XCTAssertEqual(preview.label,"轻量备份")
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@", "7 首歌曲")).firstMatch.exists)
                capture("RestorePreview")
            }
            if id == "transfer" {
                tap("transfer-start")
                let address = app.descendants(matching:.any)["transfer-address"].firstMatch
                XCTAssertTrue(address.waitForExistence(timeout:30),"Loopback listener must publish its address")
                tap("transfer-browser")
                Thread.sleep(forTimeInterval:2)
                capture("BrowserUpload")
                let completed = app.staticTexts["browser-import-completed"].firstMatch
                XCTAssertTrue(completed.waitForExistence(timeout:45), "Browser upload did not finish")
                capture("BrowserCompleted")
                tap("browser-done")
                app.swipeUp()
                let count = app.staticTexts["wifi-count"].firstMatch
                XCTAssertTrue(count.waitForExistence(timeout:10))
                XCTAssertTrue(count.label.contains("已导入 1 首"),count.label)
                capture("WiFiRunning")
            } else { back() }
        }
        app.terminate()
    }

    @MainActor func testDesignTour() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TEST_FOLDER"] = UUID().uuidString
        app.launchArguments = ["--test-library","--empty-library","-AppleLanguages","(zh-Hans)"]
        func press(_ id: String) {
            let target = app.descendants(matching:.any)[id].firstMatch
            XCTAssertTrue(target.waitForExistence(timeout:25),id)
            target.tap()
        }
        func back() {
            let item = app.navigationBars.buttons.firstMatch
            XCTAssertTrue(item.waitForExistence(timeout:12))
            item.tap()
        }
        func segment(_ index: Int) {
            let button = app.segmentedControls.firstMatch.buttons.element(boundBy:index)
            XCTAssertTrue(button.waitForExistence(timeout:15))
            button.tap()
        }
        app.launch()
        press("open-library")
        XCTAssertTrue(app.segmentedControls.firstMatch.waitForExistence(timeout:15))
        capture("EmptyLibrary")
        app.terminate()
        app.launchArguments.removeAll { $0 == "--empty-library" }
        app.launch()
        XCTAssertTrue(app.buttons["song-Studio"].firstMatch.waitForExistence(timeout:40))
        press("open-library")
        segment(2)
        XCTAssertTrue(app.descendants(matching:.any)["album-entry"].firstMatch.waitForExistence(timeout:15))
        capture("Albums")
        press("album-entry")
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout:15))
        capture("AlbumDetail")
        back()
        segment(1)
        press("artist-entry")
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout:15))
        capture("ArtistDetail")
        back()
        segment(0)
        XCTAssertTrue(app.buttons["song-Studio"].firstMatch.waitForExistence(timeout:15))
        app.swipeUp()
        app.swipeDown()
        press("song-Studio")
        for _ in 0..<3 {
            press("expand-player")
            press("collapse")
            XCTAssertTrue(app.buttons["expand-player"].firstMatch.waitForExistence(timeout:15))
        }
        app.tabBars.buttons.element(boundBy:3).tap()
        press("theme-settings")
        capture("ThemeSettings")
        press("theme-black")
        capture("PureBlack")
        press("theme-light")
        back()
        app.terminate()
    }

    @MainActor func testTabRootsAndLastControl() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TEST_FOLDER"] = UUID().uuidString
        app.launchArguments = ["--test-library","-AppleLanguages","(zh-Hans)"]
        app.launch()
        func tab(_ n:Int) { app.tabBars.buttons.element(boundBy:n).tap() }
        func hit(_ id:String) {
            let row = app.descendants(matching:.any)[id].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout:35),id)
            row.tap()
        }
        hit("song-Studio")
        let mini = app.buttons["expand-player"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout:15))
        tab(3)
        hit("sound-center")
        tab(0)
        XCTAssertTrue(app.buttons["open-library"].waitForExistence(timeout:12))
        tab(3)
        hit("sound-center")
        tab(3)
        XCTAssertTrue(app.descendants(matching:.any)["theme-settings"].firstMatch.waitForExistence(timeout:12))
        app.swipeUp()
        let last = app.descendants(matching:.any)["licenses"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout:12))
        XCTAssertLessThanOrEqual(last.frame.maxY,mini.frame.minY+1)
        capture("SettingsBottom")
        last.tap()
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout:12))
        tab(1)
        hit("playlists")
        tab(2)
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout:12))
        tab(1)
        hit("playlists")
        hit("expand-player")
        hit("collapse")
        XCTAssertTrue(app.descendants(matching:.any)["playlist-落日与远行"].firstMatch.waitForExistence(timeout:15))
        app.terminate()
    }

    @MainActor private func capture(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
