import XCTest
@testable import HEX

extension AutocorrectEngineTests {
    func testHungarianRevisionScoresBothSides() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled(KeyboardLanguage.hungarian.rawValue))
        let decoder = TypingDecoder(model: model)
        XCTAssertEqual(decoder.hungarianRevision("meg", previous: nil, next: "egy"), "még")
        XCTAssertEqual(decoder.hungarianRevision("fel", previous: nil, next: "nyolc"), "fél")
        XCTAssertNil(decoder.hungarianRevision("meg", previous: "írok", next: "egy"))
        XCTAssertNil(decoder.hungarianRevision("meg", previous: "tette", next: "mindig"))
        XCTAssertNil(decoder.hungarianRevision("meg", previous: nil, next: "kell"))
        XCTAssertNil(decoder.hungarianRevision("meg", previous: nil, next: "dolgozom"))
        XCTAssertNil(model.singleHungarianAccent("kor")) // kör and kór compete
        XCTAssertNil(model.singleHungarianAccent("Meg"))
        XCTAssertNil(model.singleHungarianAccent("még"))
    }
}
