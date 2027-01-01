import XCTest

final class HomeLayoutTests: XCTestCase {
    private let window = CGRect(x: 0, y: 0, width: 466, height: 678)
    private let expense = CGRect(x: 16, y: 586.7, width: 350, height: 56.7)
    private let side = CGRect(x: 382, y: 0, width: 84, height: 678)
    private let add = CGRect(x: 398, y: 600, width: 52, height: 52)

    func testUnaBarraLateralNoTapaElGasto() {
        for bars in [[side], [window], [window.insetBy(dx: 0, dy: 20)], [add], []] {
            let layout = HomeLayout(window: window, row: expense, navigation: side, bars: bars, plus: add)
            XCTAssertTrue(layout.fits)
        }
        let tooWide = CGRect(x: expense.minX, y: expense.minY, width: side.minX - expense.minX + 1, height: expense.height)
        XCTAssertFalse(HomeLayout(window: window, row: tooWide, navigation: nil, bars: [side], plus: add).fits)
    }

    func testLaBarraInferiorCuentaAunqueElMasQuedeALaDerecha() {
        let bottom = CGRect(x: 0, y: 590, width: window.width, height: 88)
        let layout = HomeLayout(window: window, row: expense, navigation: nil, bars: [bottom], plus: add)
        XCTAssertFalse(layout.fits)
    }

    func testSinMedidaDeBarraCuentaHastaElUltimoPuntoDelRenglon() {
        let button = add.offsetBy(dx: -40, dy: 0)
        func fits(_ row: CGRect) -> Bool {
            HomeLayout(window: window, row: row, navigation: nil, bars: [window], plus: button).fits
        }
        let clear = expense.offsetBy(dx: 0, dy: button.minY - 16 - expense.maxY)
        XCTAssertTrue(fits(clear))
        XCTAssertFalse(fits(clear.offsetBy(dx: 0, dy: 1)))
        XCTAssertFalse(fits(expense))
    }

    func testFueraDeLaVentanaOBajoElTituloNoCabe() {
        let title = CGRect(x: 0, y: 0, width: window.width, height: 60)
        for row in [CGRect.zero, expense.offsetBy(dx: 0, dy: 40), expense.offsetBy(dx: 0, dy: -540)] {
            XCTAssertFalse(HomeLayout(window: window, row: row, navigation: title, bars: [], plus: add).fits)
        }
    }

    /// «Algo no se anotó bien» sat behind the magnifying glass and the tap opened nothing (2027-01-01).
    func testRowBehindSearchDoesNotFit() {
        let window = CGRect(x: 0, y: 0, width: 402, height: 874)
        let add = CGRect(x: 331, y: 803, width: 38, height: 38), search = CGRect(x: 33, y: 803, width: 38, height: 38)
        let row = CGRect(x: 40, y: 790, width: 194, height: 44)
        XCTAssertFalse(HomeLayout(window: window, row: row, navigation: nil, bars: [window], plus: add, search: search).fits)
        XCTAssertTrue(HomeLayout(window: window, row: row.offsetBy(dx: 0, dy: -60), navigation: nil, bars: [window], plus: add,
                                 search: search).fits)
    }
}
