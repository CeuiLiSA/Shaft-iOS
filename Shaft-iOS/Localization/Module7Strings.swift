import Foundation

/// Bundled 7-language copy catalog for Module 7 features (Web login verification,
/// cloud history recovery dialog, bottom bar label toggle, comments-disabled state,
/// title search menu, download concurrency tier gate, haptics description, and
/// bulk download badges).
struct Module7Copy: Sendable {
    let tag: String

    private static let tables: [String: [String: String]] = {
        let bundles = [Bundle.main, Bundle(for: BundleAnchor.self)]
        for bundle in bundles {
            if let url = bundle.url(forResource: "module7-strings", withExtension: "json"),
               let data = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode([String: [String: String]].self, from: data) {
                return decoded
            }
        }
        return [:]
    }()

    private final class BundleAnchor {}

    static var allKeys: Set<String> {
        Set(tables["zh-Hans"]?.keys.map { $0 } ?? [])
    }

    static func supportedLocales() -> [String] {
        Array(tables.keys).sorted()
    }

    static func rawTable(for locale: String) -> [String: String] {
        tables[locale] ?? [:]
    }

    func callAsFunction(_ key: String) -> String {
        if let hit = Self.tables[tag]?[key] { return hit }
        if tag.hasPrefix("zh-Hant"), let hit = Self.tables["zh-Hant"]?[key] { return hit }
        if tag.hasPrefix("zh"), let hit = Self.tables["zh-Hans"]?[key] { return hit }
        if let hit = Self.tables["en"]?[key] { return hit }
        return Self.tables["zh-Hans"]?[key] ?? key
    }

    func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: self(key), locale: Locale(identifier: tag), arguments: args)
    }
}
