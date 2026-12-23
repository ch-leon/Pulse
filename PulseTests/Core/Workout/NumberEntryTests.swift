import XCTest
@testable import Pulse

final class NumberEntryTests: XCTestCase {
    func testReadsWholeAndDecimalNumbers() {
        XCTAssertEqual(NumberEntry.value("80"), 80)
        XCTAssertEqual(NumberEntry.value("47.5"), 47.5)
        XCTAssertEqual(NumberEntry.value("47,5"), 47.5)
        XCTAssertEqual(NumberEntry.value(" 0 "), 0)
    }

    func testRejectsAnythingThatIsNotAUsableNumber() {
        for draft in [nil, "", ".", "abc", "-5", "nan", "inf", "1.2.3"] {
            XCTAssertNil(NumberEntry.value(draft), "\(draft ?? "nil") should be rejected")
        }
    }

    /// Converting a huge Double to Int crashes, so it must not get that far.
    func testRejectsNumbersTooLargeToBeASet() {
        XCTAssertEqual(NumberEntry.value("9999"), 9999)
        XCTAssertNil(NumberEntry.value("99999999999999999999"))
    }
}
