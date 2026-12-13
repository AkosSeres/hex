import XCTest
@testable import HEX

@MainActor
final class HexConnectionTests: XCTestCase {
    func testGroupForSignedAndOriginalTargets() {
        let base = "anomaly.hex.mobile"
        for suffix in ["", ".keyboard"] {
            for team in ["", ".A123456789"] {
                XCTAssertEqual(HexInstallation.group(for: base + team + suffix), "group." + base + team)
            }
        }
        for id in [base + ".research.keyboard", base + ".invalid", "other.A123456789"] {
            XCTAssertEqual(HexInstallation.group(for: id), "group." + base)
        }
    }

    func testOnlyFreshFullAccessEchoConfirmsConnection() throws {
        let name = UUID().uuidString
        let app = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { app.removePersistentDomain(forName: name) }
        let keyboard = KeyboardBridge(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
        let first = HexConnectionProbe.start(in: app)
        keyboard.recordFullAccess(.init(isOn: false, at: 1, launchedAt: 0))
        XCTAssertFalse(HexConnectionProbe.received(first, in: app))
        keyboard.recordFullAccess(.init(isOn: true, at: 2, launchedAt: 0))
        XCTAssertTrue(HexConnectionProbe.received(first, in: app))
        let second = HexConnectionProbe.start(in: app)
        XCTAssertFalse(HexConnectionProbe.received(second, in: app))
    }
}
