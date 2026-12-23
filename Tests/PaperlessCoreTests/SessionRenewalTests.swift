import XCTest
@testable import PaperlessCore

final class SessionRenewalTests: XCTestCase {
    private let current = PaperlessSession(serverURL: "https://paperless.example", token: "alt", username: "Erika Muster")

    private func login(server: String = "https://paperless.example", as username: String?) -> PaperlessSession {
        PaperlessSession(serverURL: server, token: "neu", username: username)
    }

    func testSameAccountKeepsItsChanges() {
        XCTAssertTrue(current.isRenewed(by: login(as: "erika"), username: "erika"))
        XCTAssertTrue(current.isRenewed(by: login(server: "https://paperless.example/", as: "erika"), username: "erika"))
    }

    func testAnotherAccountOrServerNeverGetsThem() {
        XCTAssertFalse(current.isRenewed(by: login(as: "max"), username: "erika"))
        XCTAssertFalse(current.isRenewed(by: login(server: "https://other.example", as: "erika"), username: "erika"))
        XCTAssertFalse(current.isRenewed(by: login(as: "Erika"), username: "erika"))
    }

    func testUnknownAccountCountsAsAnotherOne() {
        // The name kept with the login is the one shown in the app, so it proves nothing.
        XCTAssertFalse(current.isRenewed(by: login(as: "Erika Muster"), username: nil))
        XCTAssertFalse(current.isRenewed(by: login(as: ""), username: ""))
        XCTAssertFalse(current.isRenewed(by: login(as: nil), username: nil))
    }
}
