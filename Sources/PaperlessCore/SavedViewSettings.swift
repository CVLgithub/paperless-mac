import Foundation

/// Where the user wants to see which saved views, and in which order. From API version 10 on
/// the server keeps this in the settings of the user instead of in the views themselves.
public struct SavedViewSettings: Codable, Equatable {
    public var sidebarVisibleIDs: [Int]
    public var dashboardVisibleIDs: [Int]
    public var sidebarSortOrder: [Int]
    public var dashboardSortOrder: [Int]

    private static let groupKey = "saved_views"
    private static let sidebarVisibleKey = "sidebar_views_visible_ids"
    private static let dashboardVisibleKey = "dashboard_views_visible_ids"
    private static let sidebarSortKey = "sidebar_views_sort_order"
    private static let dashboardSortKey = "dashboard_views_sort_order"

    public init(
        sidebarVisibleIDs: [Int] = [],
        dashboardVisibleIDs: [Int] = [],
        sidebarSortOrder: [Int] = [],
        dashboardSortOrder: [Int] = []
    ) {
        self.sidebarVisibleIDs = sidebarVisibleIDs
        self.dashboardVisibleIDs = dashboardVisibleIDs
        self.sidebarSortOrder = sidebarSortOrder
        self.dashboardSortOrder = dashboardSortOrder
    }

    /// Reads the `settings` object of `/api/ui_settings/`. What is missing there is empty.
    public init(settings: [String: AnyCodableValue]) {
        let group = settings[Self.groupKey]?.objectValue ?? [:]
        func ids(_ key: String) -> [Int] { (group[key]?.arrayValue ?? []).compactMap(Self.viewID) }
        self.init(
            sidebarVisibleIDs: ids(Self.sidebarVisibleKey),
            dashboardVisibleIDs: ids(Self.dashboardVisibleKey),
            sidebarSortOrder: ids(Self.sidebarSortKey),
            dashboardSortOrder: ids(Self.dashboardSortKey)
        )
    }

    /// For views that bring their own flags: the demo and answers of older API versions.
    public init?(flagsOf views: [SavedView]) {
        guard views.contains(where: { $0.showInSidebar != nil || $0.showOnDashboard != nil }) else { return nil }
        self.init(
            sidebarVisibleIDs: views.filter { $0.showInSidebar == true }.map { $0.id },
            dashboardVisibleIDs: views.filter { $0.showOnDashboard == true }.map { $0.id }
        )
    }

    public func sidebarViews(from views: [SavedView]) -> [SavedView] {
        Self.visible(views, ids: sidebarVisibleIDs, order: sidebarSortOrder)
    }

    public func dashboardViews(from views: [SavedView]) -> [SavedView] {
        Self.visible(views, ids: dashboardVisibleIDs, order: dashboardSortOrder)
    }

    /// Like the web interface: first the views the user has sorted, then the others as delivered.
    private static func visible(_ views: [SavedView], ids: [Int], order: [Int]) -> [SavedView] {
        let shown = Set(ids)
        let candidates = views.filter { shown.contains($0.id) }
        guard !order.isEmpty else { return candidates }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let sorted = candidates
            .filter { rank[$0.id] != nil }
            .sorted { (rank[$0.id] ?? 0) < (rank[$1.id] ?? 0) }
        return sorted + candidates.filter { rank[$0.id] == nil }
    }

    /// Shows or hides one view and leaves every other setting as it is. `nil` for a place keeps it.
    /// Returns `nil` if the settings already say so and nothing has to be saved.
    public static func settingVisibility(
        of viewID: Int,
        inSidebar: Bool?,
        onDashboard: Bool?,
        in settings: [String: AnyCodableValue]
    ) throws -> [String: AnyCodableValue]? {
        var group: [String: AnyCodableValue]
        switch settings[groupKey] {
        case nil, .null?: group = [:]
        case .object(let known)?: group = known
        default: throw unreadable
        }
        var isChanged = false

        for (key, visible) in [(sidebarVisibleKey, inSidebar), (dashboardVisibleKey, onDashboard)] {
            guard let visible = visible else { continue }
            var ids: [AnyCodableValue]
            switch group[key] {
            case nil, .null?: ids = []
            case .array(let known)?: ids = known
            default: throw unreadable
            }
            guard ids.contains(where: { Self.viewID($0) == viewID }) != visible else { continue }
            if visible {
                ids.append(.int(viewID))
            } else {
                ids.removeAll { Self.viewID($0) == viewID }
            }
            group[key] = .array(ids)
            isChanged = true
        }

        guard isChanged else { return nil }
        var result = settings
        result[groupKey] = .object(group)
        return result
    }

    private static let unreadable = PaperlessAPIError.parse(
        "Die Einstellungen der gespeicherten Ansichten haben eine unbekannte Form und wurden nicht geändert."
    )

    /// Settings migrated from older versions may hold the numbers as text.
    private static func viewID(_ value: AnyCodableValue) -> Int? {
        switch value {
        case .int(let id): return id
        case .string(let text): return Int(text)
        default: return nil
        }
    }
}
