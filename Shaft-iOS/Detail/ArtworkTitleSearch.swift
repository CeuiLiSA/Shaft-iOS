import SwiftUI
import UIKit

/// Extracts normalized full title and optional episode/status-stripped series core title
/// (`a975385fa`, 1:1 port of `TitleSearchQueryResolver`).
///
/// Strips trailing episode/volume/status markers such as `第3話`, `#12`, `(2)`, `Ep.5`,
/// `その3`, `前編`, `【完結】`, `1/3`, `③`, while refusing to over-strip titles like
/// `Persona 5`, `FF14`, `2026`, or `第1話` (requires at least 2 non-whitespace Unicode scalars).
enum TitleSearchQueryResolver {
    struct TitleQueries: Equatable, Sendable {
        let fullTitle: String
        let coreTitle: String?
    }

    private static let minCoreScalarCount = 2

    private static let whitespaceRegex = try! NSRegularExpression(
        pattern: #"[\r\n\t\u3000\s]+"#,
        options: []
    )

    private static let trailingBracketSuffixRegex = try! NSRegularExpression(
        pattern: #"\s*[【\[（(]\s*(?:第?\s*[0-9０-９一二三四五六七八九十百千]+\s*[話话回章幕巻卷編编部]?|[#＃]\s*[0-9０-９]+|No\.?\s*[0-9０-９]+|(?:ep|episode|ch|chap|chapter|vol|part)\.?\s*[0-9０-９]+|[0-9０-９]+\s*/\s*[0-9０-９]+|(?:前|中|後|后)[編编篇話话]|続|续|完[結结]?|番外[編编篇]?|[①-⑳])\s*[】\]）)]$"#,
        options: [.caseInsensitive]
    )

    private static let trailingEpisodeSuffixRegex = try! NSRegularExpression(
        pattern: #"(?:\s+|(?<=[\u3400-\u4DBF\u4E00-\u9FFF\u3040-\u309F\u30A0-\u30FF\u3005\u30FC\uAC00-\uD7AF\uFF66-\uFF9F】\]）)』」]))(?:第\s*[0-9０-９一二三四五六七八九十百千]+\s*[話话回章幕巻卷編编部]|(?:其の|その)\s*[0-9０-９一二三四五六七八九十百千]+|[#＃]\s*[0-9０-９]+|No\.?\s*[0-9０-９]+|(?:ep|episode|ch|chap|chapter|vol|part)\.?\s*[0-9０-９]+|[①-⑳]|(?:前|中|後|后)[編编篇])$"#,
        options: [.caseInsensitive]
    )

    private static let trailingFractionSuffixRegex = try! NSRegularExpression(
        pattern: #"\s+[0-9０-９]+\s*/\s*[0-9０-９]+$"#,
        options: []
    )

    private static let trailingSeparatorRegex = try! NSRegularExpression(
        pattern: #"[\s\-—–・·:：/~〜]+$"#,
        options: []
    )

    static func resolve(_ rawTitle: String?) -> TitleQueries? {
        guard let rawTitle else { return nil }
        let full = replaceMatches(whitespaceRegex, in: rawTitle, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !full.isEmpty else { return nil }

        var candidate = full
        for _ in 0..<3 {
            let next = stripOnce(candidate)
            if next == candidate { break }
            candidate = next
        }

        let core: String? = (candidate != full && nonWhitespaceScalarCount(candidate) >= minCoreScalarCount)
            ? candidate
            : nil
        return TitleQueries(fullTitle: full, coreTitle: core)
    }

    private static func stripOnce(_ input: String) -> String {
        let stripped: String
        if hasMatch(trailingBracketSuffixRegex, in: input) {
            stripped = replaceMatches(trailingBracketSuffixRegex, in: input, with: "")
        } else if hasMatch(trailingEpisodeSuffixRegex, in: input) {
            stripped = replaceMatches(trailingEpisodeSuffixRegex, in: input, with: "")
        } else if hasMatch(trailingFractionSuffixRegex, in: input) {
            stripped = replaceMatches(trailingFractionSuffixRegex, in: input, with: "")
        } else {
            return input
        }
        guard stripped != input else { return input }
        return replaceMatches(trailingSeparatorRegex, in: stripped, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hasMatch(_ regex: NSRegularExpression, in text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func replaceMatches(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    private static func nonWhitespaceScalarCount(_ text: String) -> Int {
        text.unicodeScalars.reduce(into: 0) { count, scalar in
            if !CharacterSet.whitespacesAndNewlines.contains(scalar) {
                count += 1
            }
        }
    }
}

enum TitleSearchAction: Equatable, Sendable {
    case searchByTitle(query: String, mangaOnly: Bool)
    case openSeries(seriesId: Int64, seriesTitle: String)
    case copyTitle(String)

    func route() -> AppRoute? {
        switch self {
        case .searchByTitle(let query, let mangaOnly):
            return .searchResults(
                word: query,
                section: "illust",
                searchTargetRaw: SearchTarget.titleCaption.rawValue,
                contentTypeRaw: mangaOnly ? IllustContentType.manga.rawValue : nil
            )
        case .openSeries(let seriesId, _):
            return .illustSeries(seriesId: seriesId)
        case .copyTitle:
            return nil
        }
    }
}

struct TitleSearchMenuItem: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let action: TitleSearchAction
}

enum ArtworkTitleSearch {
    static func buildMenuItems(
        illust: Illust,
        copy: Module7Copy,
        includeSeriesShortcut: Bool = true
    ) -> [TitleSearchMenuItem] {
        guard let queries = TitleSearchQueryResolver.resolve(illust.title) else { return [] }
        var items: [TitleSearchMenuItem] = []
        let isManga = illust.type == "manga"

        if isManga {
            if let core = queries.coreTitle {
                items.append(.init(
                    id: "series-manga",
                    label: copy.format("v3_title_search_series_manga", core),
                    action: .searchByTitle(query: core, mangaOnly: true)
                ))
                items.append(.init(
                    id: "full-manga",
                    label: copy.format("v3_title_search_full_manga", queries.fullTitle),
                    action: .searchByTitle(query: queries.fullTitle, mangaOnly: true)
                ))
                items.append(.init(
                    id: "series-all",
                    label: copy.format("v3_title_search_all_artworks", core),
                    action: .searchByTitle(query: core, mangaOnly: false)
                ))
            } else {
                items.append(.init(
                    id: "manga-only",
                    label: copy.format("v3_title_search_manga", queries.fullTitle),
                    action: .searchByTitle(query: queries.fullTitle, mangaOnly: true)
                ))
                items.append(.init(
                    id: "all-artworks",
                    label: copy.format("v3_title_search_all_artworks", queries.fullTitle),
                    action: .searchByTitle(query: queries.fullTitle, mangaOnly: false)
                ))
            }
        } else {
            if let core = queries.coreTitle {
                items.append(.init(
                    id: "series-all",
                    label: copy.format("v3_title_search_series_all", core),
                    action: .searchByTitle(query: core, mangaOnly: false)
                ))
                items.append(.init(
                    id: "full-all",
                    label: copy.format("v3_title_search_full_all", queries.fullTitle),
                    action: .searchByTitle(query: queries.fullTitle, mangaOnly: false)
                ))
            } else {
                items.append(.init(
                    id: "exact",
                    label: copy.format("v3_title_search_exact", queries.fullTitle),
                    action: .searchByTitle(query: queries.fullTitle, mangaOnly: false)
                ))
            }
        }

        if includeSeriesShortcut,
           let series = illust.series,
           let seriesId = series.id, seriesId > 0,
           let seriesTitle = series.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !seriesTitle.isEmpty {
            items.append(.init(
                id: "open-series",
                label: copy.format("v3_title_search_open_series", seriesTitle),
                action: .openSeries(seriesId: seriesId, seriesTitle: seriesTitle)
            ))
        }

        items.append(.init(
            id: "copy-title",
            label: copy("v3_title_copy"),
            action: .copyTitle(queries.fullTitle)
        ))
        return items
    }
}

extension View {
    func artworkTitleSearchDialog(
        illust: Illust?,
        isPresented: Binding<Bool>,
        includeSeriesShortcut: Bool,
        copy: Module7Copy,
        cancelLabel: String,
        onAction: @escaping (TitleSearchAction) -> Void
    ) -> some View {
        let queries = illust.flatMap { TitleSearchQueryResolver.resolve($0.title) }
        let items = illust.map {
            ArtworkTitleSearch.buildMenuItems(
                illust: $0,
                copy: copy,
                includeSeriesShortcut: includeSeriesShortcut
            )
        } ?? []
        return confirmationDialog(
            queries?.fullTitle ?? copy("v3_search_title"),
            isPresented: isPresented,
            titleVisibility: .visible
        ) {
            ForEach(items) { item in
                Button(item.label) {
                    onAction(item.action)
                }
            }
            Button(cancelLabel, role: .cancel) {}
        }
    }
}
