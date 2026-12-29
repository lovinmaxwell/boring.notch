import XCTest
@testable import boringNotch

/// A key whose English text differs from the key itself (such as `capture_area`) shows up
/// raw in any language whose table lacks it, so every language the app ships must have it,
/// in English until it is translated.
final class LocalizationFallbackTests: XCTestCase {
    private func table(_ language: String) throws -> [String: String] {
        let path = try XCTUnwrap(
            Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language),
            "no Localizable.strings for \(language)")
        return try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
    }

    func testEveryLanguageHasEveryKeyThatIsNotItsOwnEnglishText() throws {
        let english = try table("en")
        let keys = english.filter { $0.key != $0.value }.map(\.key).sorted()
        XCTAssertTrue(keys.contains("capture_area"))
        let languages = Bundle.main.localizations.filter { $0 != "en" && $0 != "Base" }
        XCTAssertTrue(languages.contains("en-GB"))
        for language in languages {
            let translated = try table(language)
            let missing = keys.filter { translated[$0] == nil }
            XCTAssertEqual(missing, [], "\(language) would show \(missing.count) raw keys")
        }
    }
}
