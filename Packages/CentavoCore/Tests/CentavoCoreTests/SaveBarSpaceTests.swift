import Testing
@testable import CentavoCore

@Suite struct SaveBarSpaceTests {
    private func mode(accessibility: Bool = true, keyboard: Bool = true, top: Double = 140,
                      bottom: Double = 348, field: Double? = 84) -> SaveBarSpace {
        SaveBarSpace(accessibility: accessibility, keyboard: keyboard, headerBottom: top,
                     keyboardTop: bottom, fieldHeight: field, touchHeight: 44)
    }

    @Test func closedDuoAndEvenATallSheetOnlyPinOneLine() {
        // On the closed Duo the name ended at 223.3 and the old summary started at 148.3.
        #expect(mode(bottom: 348, field: 223.3 - 140) == .compact)
        #expect(mode(bottom: 148.3, field: 223.3 - 140) == .inline)
        #expect(mode(bottom: 900) == .compact)
    }

    @Test func keyboardAndFieldCanChangeIndependently() {
        #expect(mode(bottom: 368, field: 180) == .compact)
        #expect(mode(bottom: 348, field: 180) == .inline)
        #expect(mode(bottom: 348, field: 164) == .compact)
        #expect(mode(top: 140.5, bottom: 348, field: 164) == .inline)
    }

    @Test func missingMeasurementsNeverGiveTheTallBar() {
        #expect(mode(bottom: 0) == .inline)
        #expect(mode(field: nil) == .inline)
        #expect(mode(field: 0) == .inline)
    }

    @Test func ordinaryTypeAndKeyboardDismissalKeepTheOriginalBar() {
        #expect(mode(accessibility: false, bottom: 0) == .standard)
        #expect(mode(keyboard: false, field: nil) == .standard)
        #expect(mode(accessibility: false, keyboard: false) == .standard)
    }
}
