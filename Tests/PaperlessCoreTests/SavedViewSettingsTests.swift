import XCTest
@testable import PaperlessCore

/// Answers have the form of a real server with API version 10; names and numbers are invented.
final class SavedViewSettingsTests: XCTestCase {
    private var client: PaperlessAPIClient!
    private let sessionBox = SessionBox()

    /// Without `show_on_dashboard` and `show_in_sidebar`, which version 10 no longer delivers.
    private static let view7 = """
    {"id":7,"name":"Offene Rechnungen","icon":"receipt","sort_field":"created","sort_reverse":true,\
    "filter_rules":[{"rule_type":6,"value":"2"},{"rule_type":3,"value":null}],"page_size":null,\
    "display_mode":"smallCards","display_fields":["title","created"],"owner":3,"user_can_change":true}
    """
    private static let view9 = """
    {"id":9,"name":"Verträge","icon":null,"sort_field":null,"sort_reverse":false,"filter_rules":[],\
    "page_size":25,"display_mode":null,"display_fields":null,"owner":3,"user_can_change":true}
    """

    private static let uiSettings = """
    {"user":{"id":3,"username":"mmuster","is_staff":false,"is_superuser":false,"groups":[1]},
     "settings":{
       "version":"2.99.0","app_title":null,"trash_delay":30,"auditlog_enabled":true,
       "update_checking":{"enabled":false,"backend_setting":"default"},
       "documentListSize":50,"slim_sidebar":false,"empty":{},"list":[],
       "theme":{"color":"#0671e3","ratio":1.5},
       "future_setting":{"deep":[{"a":1,"b":[true,null,"x"]},[]]},
       "saved_views":{
         "warn_on_unsaved_change":true,"sidebar_views_show_count":false,
         "dashboard_views_visible_ids":[9],"sidebar_views_visible_ids":[7,"9",42],
         "sidebar_views_sort_order":[9,7],"unknown_part":{"keep":"me"}}},
     "permissions":["view_savedview","change_uisettings"]}
    """

    override func setUp() {
        super.setUp()
        CountingMockURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingMockURLProtocol.self]
        sessionBox.session = PaperlessSession(serverURL: "https://mock.paperless.invalid", token: "unit-test-token")
        client = PaperlessAPIClient(
            urlSession: URLSession(configuration: config),
            sessionProvider: { [sessionBox] in sessionBox.session }
        )
    }

    private func answer(_ request: URLRequest, status: Int = 200, _ body: String) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"]
        )!
        return (response, Data(body.utf8))
    }

    private func object(_ data: Data) -> NSDictionary {
        ((try? JSONSerialization.jsonObject(with: data)) as? NSDictionary) ?? [:]
    }

    private func view(_ id: Int, sidebar: Bool? = nil, dashboard: Bool? = nil) -> SavedView {
        SavedView(id: id, name: "Ansicht \(id)", showOnDashboard: dashboard, showInSidebar: sidebar)
    }

    // MARK: - Reading

    func testListOfVersion10IsRead() {
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json; version=10")
            return answer(request, """
            {"count":2,"next":null,"previous":null,"results":[\(Self.view7),\(Self.view9)]}
            """)
        }
        let done = expectation(description: "list")
        client.fetchAllSavedViews { result in
            switch result {
            case .success(let views):
                XCTAssertEqual(views.map { $0.id }, [7, 9])
                XCTAssertNil(views[0].showInSidebar)
                XCTAssertNil(views[0].showOnDashboard)
                XCTAssertEqual(views[0].filterRules.count, 2)
                XCTAssertNil(views[1].sortField)
                XCTAssertNil(SavedViewSettings(flagsOf: views))
            case .failure(let error):
                XCTFail("\(error)")
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testCreatingAViewUnderstandsVersion10AndDoesNotSendOldFlags() {
        CountingMockURLProtocol.handler = { [self] request in
            let body = object(CountingMockURLProtocol.bodyData(from: request))
            XCTAssertNil(body["show_on_dashboard"])
            XCTAssertNil(body["show_in_sidebar"])
            XCTAssertEqual(body["name"] as? String, "Offene Rechnungen")
            return answer(request, status: 201, Self.view7)
        }
        let done = expectation(description: "create")
        client.createSavedView(SavedViewPayload(
            name: "Offene Rechnungen", showOnDashboard: true, showInSidebar: true
        )) { result in
            if case .failure(let error) = result { XCTFail("The view exists, an error here leads to duplicates: \(error)") }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testSearchFindsViewsOfVersion10() throws {
        let json = #"{"total":1,"documents":[],"saved_views":[\#(Self.view7)]}"#
        let result = try JSONDecoder().decode(GlobalSearchResult.self, from: Data(json.utf8))
        XCTAssertEqual(result.savedViews.map { $0.id }, [7])
    }

    func testVisibilityAndOrderComeFromTheUserSettings() throws {
        let stored = try JSONDecoder().decode(UiSettings.self, from: Data(Self.uiSettings.utf8))
        let settings = SavedViewSettings(settings: stored.settings)
        XCTAssertEqual(settings.sidebarVisibleIDs, [7, 9, 42])
        XCTAssertEqual(settings.dashboardVisibleIDs, [9])
        XCTAssertEqual(settings.sidebarSortOrder, [9, 7])
        XCTAssertEqual(settings.dashboardSortOrder, [])

        let views = [view(7), view(8), view(9)]
        XCTAssertEqual(settings.sidebarViews(from: views).map { $0.id }, [9, 7])
        XCTAssertEqual(settings.dashboardViews(from: views).map { $0.id }, [9])
    }

    func testUnsortedViewsFollowTheSortedOnes() {
        let settings = SavedViewSettings(sidebarVisibleIDs: [1, 2, 3, 4], sidebarSortOrder: [3, 99, 1])
        XCTAssertEqual(settings.sidebarViews(from: (1...5).map { view($0) }).map { $0.id }, [3, 1, 2, 4])
    }

    func testNothingIsVisibleWithoutSettings() {
        XCTAssertEqual(SavedViewSettings(settings: [:]), SavedViewSettings())
        XCTAssertEqual(SavedViewSettings(settings: ["saved_views": .null]), SavedViewSettings())
        XCTAssertTrue(SavedViewSettings().sidebarViews(from: [view(1)]).isEmpty)
    }

    func testFlagsOfTheViewsCountIfTheyAreThere() {
        let views = [view(1, sidebar: true, dashboard: false), view(2, sidebar: false, dashboard: true)]
        let settings = SavedViewSettings(flagsOf: views)
        XCTAssertEqual(settings, SavedViewSettings(sidebarVisibleIDs: [1], dashboardVisibleIDs: [2]))
    }

    // MARK: - Writing

    func testChangingVisibilityKeepsEveryOtherSetting() throws {
        var sent: NSDictionary?
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.rawPath, "/api/ui_settings/")
            if request.httpMethod == "GET" { return answer(request, Self.uiSettings) }
            XCTAssertEqual(request.httpMethod, "POST")
            sent = object(CountingMockURLProtocol.bodyData(from: request))
            return answer(request, #"{"success":true}"#)
        }
        let done = expectation(description: "change")
        client.changeUiSettings({
            try SavedViewSettings.settingVisibility(of: 12, inSidebar: true, onDashboard: nil, in: $0)
        }, completion: { result in
            switch result {
            case .success(let settings):
                XCTAssertEqual(SavedViewSettings(settings: settings).sidebarVisibleIDs, [7, 9, 42, 12])
            case .failure(let error):
                XCTFail("\(error)")
            }
            done.fulfill()
        })
        wait(for: [done], timeout: 2)

        let original = try XCTUnwrap(object(Data(Self.uiSettings.utf8))["settings"] as? NSDictionary)
        let expected = try XCTUnwrap(original.mutableCopy() as? NSMutableDictionary)
        let views = try XCTUnwrap((original["saved_views"] as? NSDictionary)?.mutableCopy() as? NSMutableDictionary)
        views["sidebar_views_visible_ids"] = [7, "9", 42, 12] as [Any]
        expected["saved_views"] = views
        XCTAssertEqual(sent, ["settings": expected] as NSDictionary)
    }

    func testBooleansStayBooleansOnTheWayBack() throws {
        let json = #"{"yes":true,"no":false,"one":1,"zero":0,"half":0.5,"none":null}"#
        let values = try JSONDecoder().decode([String: AnyCodableValue].self, from: Data(json.utf8))
        XCTAssertEqual(values, [
            "yes": .bool(true), "no": .bool(false), "one": .int(1), "zero": .int(0), "half": .double(0.5), "none": .null
        ])
        XCTAssertEqual(try JSONDecoder().decode([String: AnyCodableValue].self, from: JSONEncoder().encode(values)), values)
    }

    func testHidingRemovesTheViewAlsoIfItsNumberIsText() throws {
        let stored = try JSONDecoder().decode(UiSettings.self, from: Data(Self.uiSettings.utf8)).settings
        let changed = try XCTUnwrap(
            SavedViewSettings.settingVisibility(of: 9, inSidebar: false, onDashboard: false, in: stored)
        )
        let settings = SavedViewSettings(settings: changed)
        XCTAssertEqual(settings.sidebarVisibleIDs, [7, 42])
        XCTAssertEqual(settings.dashboardVisibleIDs, [])
        XCTAssertEqual(settings.sidebarSortOrder, [9, 7])
    }

    func testMissingPartsAreCreatedAndUnknownFormsAreNotOverwritten() throws {
        let created = try XCTUnwrap(
            SavedViewSettings.settingVisibility(of: 1, inSidebar: true, onDashboard: true, in: ["language": .string("de")])
        )
        XCTAssertEqual(created["language"], .string("de"))
        XCTAssertEqual(
            SavedViewSettings(settings: created),
            SavedViewSettings(sidebarVisibleIDs: [1], dashboardVisibleIDs: [1])
        )
        for broken in [["saved_views": .string("?")], ["saved_views": .object(["sidebar_views_visible_ids": .int(1)])]]
            as [[String: AnyCodableValue]] {
            XCTAssertThrowsError(
                try SavedViewSettings.settingVisibility(of: 1, inSidebar: true, onDashboard: nil, in: broken)
            )
        }
    }

    func testNothingIsSavedIfNothingChanges() {
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "GET")
            return answer(request, Self.uiSettings)
        }
        let done = expectation(description: "unchanged")
        client.changeUiSettings({
            try SavedViewSettings.settingVisibility(of: 7, inSidebar: true, onDashboard: false, in: $0)
        }, completion: { result in
            if case .failure(let error) = result { XCTFail("\(error)") }
            done.fulfill()
        })
        wait(for: [done], timeout: 2)
        XCTAssertEqual(CountingMockURLProtocol.requestCount, 1)
    }

    func testNothingIsSavedIfTheSettingsCannotBeLoadedOrRead() {
        let answers: [(Int, String)] = [
            (500, "{}"),
            (403, #"{"detail":"Keine Berechtigung"}"#),
            (200, "<html>Wartung</html>"),
            (200, #"{"user":{"id":3,"username":"mmuster"},"permissions":[]}"#),
            (200, #"{"user":{"id":3,"username":"mmuster"},"settings":null}"#),
            (200, #"{"user":{"id":3,"username":"mmuster"},"settings":[]}"#)
        ]
        for (status, body) in answers {
            CountingMockURLProtocol.reset()
            CountingMockURLProtocol.handler = { [self] request in
                XCTAssertEqual(request.httpMethod, "GET", "Wrote after: \(status) \(body)")
                return answer(request, status: status, body)
            }
            let done = expectation(description: "not loaded")
            client.changeUiSettings({ _ in
                XCTFail("Nothing to change after: \(status) \(body)")
                return ["lost": .bool(true)]
            }, completion: { result in
                if case .success = result { XCTFail("Reported success after: \(status) \(body)") }
                done.fulfill()
            })
            wait(for: [done], timeout: 2)
            XCTAssertEqual(CountingMockURLProtocol.requestCount, 1)
        }
    }

    func testChangesAtTheSameTimeDoNotOverwriteEachOther() {
        var stored = Self.uiSettings
        CountingMockURLProtocol.handler = { [self] request in
            guard request.httpMethod == "POST" else { return answer(request, stored) }
            stored = String(data: CountingMockURLProtocol.bodyData(from: request), encoding: .utf8) ?? ""
            return answer(request, #"{"success":true}"#)
        }
        let done = expectation(description: "all changes")
        done.expectedFulfillmentCount = 5
        for id in 101...105 {
            client.changeUiSettings({
                try SavedViewSettings.settingVisibility(of: id, inSidebar: true, onDashboard: nil, in: $0)
            }, completion: { result in
                if case .failure(let error) = result { XCTFail("\(error)") }
                done.fulfill()
            })
        }
        wait(for: [done], timeout: 5)
        let settings = (object(Data(stored.utf8))["settings"] as? NSDictionary)?["saved_views"] as? NSDictionary
        XCTAssertEqual(settings?["sidebar_views_visible_ids"] as? NSArray, [7, "9", 42, 101, 102, 103, 104, 105])
    }

    func testSettingsOfOneAccountAreNeverSavedToAnother() {
        CountingMockURLProtocol.handler = { [self] request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Token unit-test-token")
            sessionBox.session = PaperlessSession(serverURL: "https://other.paperless.invalid", token: "other-token")
            return answer(request, Self.uiSettings)
        }
        let done = expectation(description: "account changed")
        client.changeUiSettings({
            try SavedViewSettings.settingVisibility(of: 12, inSidebar: true, onDashboard: nil, in: $0)
        }, completion: { result in
            guard case .failure(.cancelled) = result else {
                XCTFail("\(result)")
                return done.fulfill()
            }
            done.fulfill()
        })
        wait(for: [done], timeout: 2)
        XCTAssertEqual(CountingMockURLProtocol.requestCount, 1)
    }

    // MARK: - Snapshot

    func testSnapshotRemembersWhereViewsAreShown() throws {
        let settings = SavedViewSettings(sidebarVisibleIDs: [7], dashboardVisibleIDs: [9], sidebarSortOrder: [7])
        let snapshot = ServerSnapshot(savedViews: [view(7), view(9)], savedViewSettings: settings)
        let read = try JSONDecoder().decode(ServerSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(read, snapshot)

        // Written by an earlier version of the app
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any])
        old["savedViewSettings"] = nil
        let data = try JSONSerialization.data(withJSONObject: old)
        XCTAssertNil(try JSONDecoder().decode(ServerSnapshot.self, from: data).savedViewSettings)
    }
}

private extension URL {
    var rawPath: String {
        URLComponents(url: self, resolvingAgainstBaseURL: false)?.path ?? path
    }
}
