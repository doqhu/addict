nonisolated struct SelectionQuirks: Sendable {
    let manualAccessibility: Bool

    private static let defaultRow = SelectionQuirks(manualAccessibility: true)
    private static let byBundleID: [String: SelectionQuirks] = [:]

    static func forApp(bundleID: String?) -> SelectionQuirks {
        bundleID.flatMap { byBundleID[$0] } ?? defaultRow
    }
}
