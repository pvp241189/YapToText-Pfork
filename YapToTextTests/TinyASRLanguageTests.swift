import XCTest
@testable import YapToText

final class TinyASRLanguageTests: XCTestCase {
    func testRussianLocalesMapToRU() {
        XCTAssertEqual(TinyASRLanguage.code(from: "ru-RU"), "ru")
        XCTAssertEqual(TinyASRLanguage.code(from: "ru_RU"), "ru")
        XCTAssertEqual(TinyASRLanguage.code(from: "ru"), "ru")
    }

    func testEnglishAndUkrainianMap() {
        XCTAssertEqual(TinyASRLanguage.code(from: "en-US"), "en")
        XCTAssertEqual(TinyASRLanguage.code(from: "en_GB"), "en")
        XCTAssertEqual(TinyASRLanguage.code(from: "uk-UA"), "uk")
        XCTAssertEqual(TinyASRLanguage.code(from: "uk_UA"), "uk")
    }

    func testUnsupportedAndAutoReturnNil() {
        XCTAssertNil(TinyASRLanguage.code(from: "auto"))
        XCTAssertNil(TinyASRLanguage.code(from: "de-DE"))
        XCTAssertNil(TinyASRLanguage.code(from: "ja-JP"))
        XCTAssertNil(TinyASRLanguage.code(from: "zh-CN"))
        XCTAssertNil(TinyASRLanguage.code(from: ""))
    }

    func testTranscriptJSONJoinsWords() {
        let json = """
        [{"text":"Hello,","start":0.1,"end":0.4},{"text":"world.","start":0.4,"end":0.8}]
        """
        XCTAssertEqual(TinyASREngine.transcript(fromJSON: json), "Hello, world.")
    }

    func testTranscriptJSONHonorsJoinFlag() {
        let json = """
        [{"text":"你","start":0.0,"end":0.1,"join":true},{"text":"好","start":0.1,"end":0.2,"join":true}]
        """
        XCTAssertEqual(TinyASREngine.transcript(fromJSON: json), "你好")
    }
}
