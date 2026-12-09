import Charts
import SwiftUI

extension ArtlistAPI {
    func yearInReview(owner: Int64, year: Int?) async throws -> YearInReviewReport {
        let query = year.map { [URLQueryItem(name: "year", value: String($0))] } ?? []
        return try await request("v1/year-in-review", uid: owner, items: query, timeout: 35)
    }
}

struct YearInReviewView: View {
    private enum Chapter: String, Identifiable {
        case cover, browsing, rhythm, revisited, actions, overlap, taste, spectrum, monthly, community, platform, library, reading, finale
        var id: Self { self }
    }

    @State private var year: Int?
    @State private var report: YearInReviewReport?
    @State private var error: String?
    @State private var page = Chapter.cover
    @State private var renderCard = false
    @State private var share: ShareTarget?
    @State private var imageNotice: String?
    @State private var mirror = BookmarkMirrorObserved.shared
    @State private var localLibrary = LibraryCounts()
    @State private var mute = MuteStore.shared
    @Environment(OnboardingStore.self) private var l10n
    private var copy: PlazaCopy { .init(tag: l10n.activeTag) }
    private var owner: Int64 { plazaCurrentUID() }

    var body: some View {
        Group {
            if let report {
                let chapters = chapters(for: report)
                VStack(spacing: 0) {
                    TabView(selection: $page) {
                        ForEach(chapters) { chapter in
                            ScrollView {
                                VStack(alignment: .leading, spacing: 20) {
                                    chapterBody(chapter, report: report)
                                }
                                .frame(maxWidth: 680, alignment: .leading)
                                .padding(24)
                                .frame(maxWidth: .infinity)
                            }
                            .tag(chapter)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    controls(chapters)
                }
            } else if let error {
                InlineError(message: error) { Task { await load() } }.padding()
            } else {
                ProgressView(text("loading")).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background {
            Rectangle().fill(Theme.v3Bg)
            LinearGradient(colors: [Theme.brand.opacity(0.19), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .navigationTitle(text("title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let current = report?.year, current >= 2026 {
                    Menu {
                        Picker(text("title"), selection: Binding(get: { year ?? current }, set: { value in
                            year = value
                            page = .cover
                        })) {
                            ForEach(availableYears(current: current), id: \.self) { value in
                                Text(String(value)).tag(value)
                            }
                        }
                    } label: { Label(String(current), systemImage: "calendar") }
                }
            }
        }
        .task(id: year) { await load() }
        .task(id: [owner, Int64(mirror.ownerCount)]) { await loadLibrary() }
        .sheet(item: $share) { V3ShareSheet(items: $0.items) }
        .alert(imageNotice ?? "", isPresented: Binding(
            get: { imageNotice != nil }, set: { if !$0 { imageNotice = nil } }
        )) {}
    }

    private func availableYears(current: Int) -> [Int] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let latest = max(current, calendar.component(.year, from: .now))
        return Array((2026...latest).reversed())
    }

    private func load() async {
        let uid = owner
        guard uid > 0 else { error = text("sign_in"); return }
        let selection = year
        error = nil
        if report?.year != selection && selection != nil { report = nil }
        do {
            let value = try await ArtlistAPI().yearInReview(owner: uid, year: selection)
            guard value.version == 1, value.year ?? 0 >= 2026, value.period != nil else {
                error = text("try_later")
                return
            }
            guard !Task.isCancelled, owner == uid, year == selection else { return }
            report = value
            for delay in [2, 4, 8, 12] {
                guard report?.sources?.actions?.status == "pending" else { break }
                try await Task.sleep(for: .seconds(delay))
                if let next = try? await ArtlistAPI().yearInReview(owner: uid, year: value.year),
                   next.version == 1, next.year == value.year, next.period != nil,
                   !Task.isCancelled, owner == uid, year == selection {
                    report = next
                    let current = chapters(for: next)
                    if !current.contains(page) { page = .cover }
                }
            }
        } catch {
            if !isCancellation(error), report == nil { self.error = text("error") }
        }
    }

    private func chapters(for report: YearInReviewReport) -> [Chapter] {
        let browsing = report.browsing
        let actions = report.actions
        let tastes = [browsing?.preferences, actions?.preferences].compactMap { $0 }
        var chapters: [Chapter] = [.cover, .browsing]
        if !(browsing?.daily ?? []).isEmpty || !(actions?.daily ?? []).isEmpty ||
            (browsing?.byHour ?? []).contains(where: { $0 > 0 }) || (actions?.byHour ?? []).contains(where: { $0 > 0 }) {
            chapters.append(.rhythm)
        }
        if !(browsing?.mostRevisited ?? []).isEmpty || browsing?.latest != nil || actions?.latestBookmark != nil {
            chapters.append(.revisited)
        }
        if actions != nil || report.sources?.actions != nil { chapters.append(.actions) }
        if let overlap = report.overlap,
           [overlap.browsedAndBookmarkedWorks, overlap.browsedAndDownloadedWorks, overlap.browsedAndFollowedCreators].contains(where: { $0 ?? 0 > 0 }) {
            chapters.append(.overlap)
        }
        if tastes.contains(where: { !($0.topArtists ?? []).isEmpty || !($0.topTags ?? []).isEmpty }) { chapters.append(.taste) }
        if tastes.contains(where: { ($0.sampledWorks ?? 0) > 0 }) { chapters.append(.spectrum) }
        if (report.months ?? []).contains(where: { $0.browsing != nil || $0.actions != nil }) { chapters.append(.monthly) }
        if report.platform?.community?.matchedWorks ?? 0 > 0 { chapters.append(.community) }
        if let platform = report.platform, platform.presence != nil || platform.translate != nil || platform.artlists != nil ||
            platform.membership != nil || platform.search != nil { chapters.append(.platform) }
        if localLibrary.works > 0 || localLibrary.authors > 0 { chapters.append(.library) }
        if !comics(in: report).isEmpty || !localDownloads(in: report).isEmpty || !localSearches(in: report).isEmpty {
            chapters.append(.reading)
        }
        return chapters + [.finale]
    }

    @ViewBuilder
    private func chapterBody(_ chapter: Chapter, report: YearInReviewReport) -> some View {
        let browsing = report.browsing
        let actions = report.actions
        switch chapter {
        case .cover:
            Text("Pixiv-Shaft").font(.headline).foregroundStyle(.tint)
            title(copy.format("year_review_hero", String(report.year ?? 0)))
            Text(text("banner_subtitle")).font(.title3).foregroundStyle(.secondary)
            if let asOf = report.period?.asOf {
                Text(copy.format("year_review_as_of", Date(timeIntervalSince1970: Double(asOf) / 1000).formatted(date: .abbreviated, time: .omitted)))
                    .foregroundStyle(.secondary)
            }
            item("", browsing?.mostRevisited?.first ?? browsing?.latest)
            Button(text("start_journey")) { page = .browsing }.buttonStyle(.borderedProminent)
        case .browsing:
            title(text("browsing"))
            metrics([("history_records", browsing?.records), ("active_days", browsing?.activeDays), ("longest_streak", browsing?.longestStreak)])
            source(report.sources?.browsing)
            item("latest_view", browsing?.latest)
        case .rhythm:
            title(text("rhythm_title"))
            YearReviewSources(browsing: browsing?.byHour, actions: actions?.byHour, copy: copy) { hours in
                YearReviewChart(title: text("hourly_title"), labels: hours.indices.map { "\($0):00" }, values: hours)
            }
            if let days = browsing?.daily, !days.isEmpty {
                YearReviewChart(title: text("heatmap_title"), labels: days.map { $0.date ?? "" }, values: days.map { $0.count ?? 0 })
            }
        case .revisited:
            title(text("revisited"))
            ForEach(Array((browsing?.mostRevisited ?? []).prefix(6).enumerated()), id: \.offset) { _, value in
                item("", value)
            }
            item("latest_view", browsing?.latest)
            item("latest_bookmark", actions?.latestBookmark)
        case .actions:
            title(text("actions"))
            let totals = actions?.totals
            metrics([("bookmarks", totals?.bookmark), ("downloads", totals?.download), ("follows", totals?.follow),
                     ("unbookmarks", totals?.unbookmark), ("unfollows", totals?.unfollow)])
            source(report.sources?.actions, actions: true)
            item("first_bookmark", actions?.firstBookmark)
            item("latest_bookmark", actions?.latestBookmark)
        case .overlap:
            title(text("overlap"))
            metrics([("browsed_bookmarked", report.overlap?.browsedAndBookmarkedWorks),
                     ("browsed_downloaded", report.overlap?.browsedAndDownloadedWorks),
                     ("browsed_followed", report.overlap?.browsedAndFollowedCreators)])
            if let comparison = report.tasteComparison {
                namedRows("shared_artists_label", (comparison.sharedTopArtists ?? []).compactMap { artist in
                    artist.name.map { ($0, (artist.browsedWorks ?? 0) + (artist.bookmarkedWorks ?? 0)) }
                })
                namedRows("shared_tags_label", (comparison.sharedTopTags ?? []).compactMap { tag in
                    tag.name.map { ($0, (tag.browsedWorks ?? 0) + (tag.bookmarkedWorks ?? 0)) }
                })
            }
        case .taste:
            title(text("taste_title"))
            YearReviewSources(browsing: browsing?.preferences, actions: actions?.preferences, copy: copy) { preferences in
                namedRows("top_artists", (preferences.topArtists ?? []).compactMap { artist in
                    artist.name.map { ($0, artist.works ?? 0) }
                })
                namedRows("top_tags", (preferences.topTags ?? []).compactMap { tag in
                    tag.name.map { ($0, tag.works ?? 0) }
                })
            }
        case .spectrum:
            title(text("spectrum_title"))
            YearReviewSources(browsing: browsing?.preferences, actions: actions?.preferences, copy: copy) { spectrum($0) }
        case .monthly:
            title(text("monthly"))
            let months = (report.months ?? []).filter { (1...12).contains($0.month ?? 0) }
            YearReviewMonthChart(months: months, copy: copy)
        case .community:
            title(text("community_title"))
            Text(text("community_subtitle")).foregroundStyle(.secondary)
            if let community = report.platform?.community {
                Text(copy.format("year_review_community_matched", (community.matchedWorks ?? 0).formatted(),
                                 (community.totalCommunityBookmarks ?? 0).formatted()))
                item("early_discovery_tag", community.earlyDiscoveryWork)
                item("most_resonant_tag", community.mostResonantWork)
                item("rare_gem_tag", community.rareGemWork)
            }
        case .platform:
            title(text("platform_title"))
            platform(report.platform)
        case .library:
            title(text("library_title"))
            Text(text("library_subtitle")).foregroundStyle(.secondary)
            metrics([("library_total", localLibrary.works)])
            if localLibrary.works > 0 {
                Text(copy.format("year_review_library_split", localLibrary.publicWorks.formatted(), localLibrary.privateWorks.formatted()))
            }
            if localLibrary.authors > 0 {
                metrics([("library_following_title", localLibrary.authors)])
                Text(copy.format("year_review_library_split", localLibrary.publicAuthors.formatted(), localLibrary.privateAuthors.formatted()))
            }
        case .reading:
            title(text("reading_title"))
            let entries = comics(in: report)
            if !entries.isEmpty {
                Text(text("comic_reading_title")).font(.headline)
                metrics([("reading_books_opened", entries.count),
                         ("reading_books_completed", entries.filter(\.completed).count),
                         ("reading_flips", entries.reduce(0) { $0 + $1.totalFlips })])
                Text(Duration.seconds(entries.reduce(0.0) { $0 + $1.totalDurationSec })
                    .formatted(.units(allowed: [.hours, .minutes], width: .wide)))
            }
            let downloads = localDownloads(in: report)
            if !downloads.isEmpty {
                Text(text("local_downloads_title")).font(.headline)
                let files = downloads.reduce(0) { $0 + $1.pageCount }
                let works = Set(downloads.map(\.id)).count
                let days = Set(downloads.map { Calendar.current.startOfDay(for: $0.savedAt) }).count
                Text(copy.format("year_review_local_downloads_summary", files.formatted(), works.formatted(), days.formatted()))
            }
            Text(text("local_habits_title")).font(.headline)
            Text(copy.format("year_review_habit_searches", localSearches(in: report).count.formatted()))
            Text(copy.format("year_review_habit_pinned", PinnedTagsStore.shared.tags.count.formatted()))
            Text(copy.format("year_review_habit_watch_later", WatchLaterStore.shared.items.count.formatted()))
            let muted = mute.mutedTags.count + mute.mutedUserIDs.count + mute.mutedNovelIDs.count + mute.mutedIllustIDs.count
            Text(copy.format("year_review_habit_mutes", muted.formatted()))
        case .finale:
            shareCard(report)
            Button(text("share_card")) { export(report, save: false) }.buttonStyle(.borderedProminent).disabled(renderCard)
            Button(text("save_card")) { export(report, save: true) }.buttonStyle(.bordered).disabled(renderCard)
            Button(text("replay")) { page = .cover }
        }
    }

    private func controls(_ chapters: [Chapter]) -> some View {
        let index = chapters.firstIndex(of: page) ?? 0
        return HStack {
            Button { if index > 0 { page = chapters[index - 1] } } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .accessibilityLabel(text("prev_page")).disabled(index == 0)
            Spacer()
            Text(copy.format("year_review_page_progress_cd", String(index + 1), String(chapters.count)))
                .font(.footnote.monospacedDigit()).accessibilityAddTraits(.updatesFrequently)
            Spacer()
            Button { if index + 1 < chapters.count { page = chapters[index + 1] } } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .accessibilityLabel(text("next_page")).disabled(index + 1 == chapters.count)
        }
        .padding(.horizontal)
        .background(.bar)
    }

    private func title(_ value: String) -> some View { Text(value).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader) }
    private func text(_ key: String) -> String { copy.text("year_review_\(key)") }

    private func metrics(_ values: [(String, Int?)]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(values.indices, id: \.self) { index in
                let (key, value) = values[index]
                if let value { LabeledContent(text(key), value: value.formatted()).font(.body.monospacedDigit()) }
            }
        }
    }

    @ViewBuilder
    private func item(_ label: String, _ value: YearInReviewItem?) -> some View {
        if let value, let id = value.id, id > 0 {
            YearReviewItemRow(value: value, id: id, label: label.isEmpty ? nil : text(label))
        }
    }

    @ViewBuilder
    private func source(_ value: YearInReviewSource?, actions: Bool = false) -> some View {
        if let status = value?.status {
            let key: String? = switch status {
            case "disabled": "source_disabled"
            case "pending": actions ? "source_actions_pending" : "source_pending"
            case "not_linked": "source_not_linked"
            case "no_coverage": "source_no_coverage"
            case "unavailable": "source_unavailable"
            default: nil
            }
            if let key { Text(text(key)).font(.footnote).foregroundStyle(.secondary) }
        }
        if let date = value?.countedSince {
            Text(copy.format(value?.truncated == true ? "year_review_truncated" : "year_review_counted_since",
                             Date(timeIntervalSince1970: Double(date) / 1000).formatted(date: .abbreviated, time: .omitted)))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func namedRows(_ heading: String, _ values: [(String, Int)]) -> some View {
        if !values.isEmpty {
            Text(text(heading)).font(.headline)
            ForEach(Array(values.prefix(12).enumerated()), id: \.offset) { _, value in
                LabeledContent(value.0, value: value.1.formatted())
            }
        }
    }

    @ViewBuilder
    private func spectrum(_ value: YearInReviewPreferences) -> some View {
        if let formats = value.workFormats {
            namedRows("spectrum_formats", [("format_illust", formats.illust), ("format_manga", formats.manga),
                                          ("format_ugoira", formats.ugoira), ("format_novel", formats.novel)]
                .compactMap { key, count in count.map { (text(key), $0) } })
        }
        if let ai = value.aiSplit {
            namedRows("spectrum_origin", [(text("ai_hand_drawn"), ai.handDrawn ?? 0), (text("ai_generated"), ai.aiGenerated ?? 0)])
        }
        if let orientation = value.orientationSplit {
            namedRows("spectrum_orientation", [(text("orient_portrait"), orientation.portrait ?? 0),
                (text("orient_landscape"), orientation.landscape ?? 0), (text("orient_square"), orientation.square ?? 0)])
        }
        if !mute.hideR18, let ratings = value.ratingSplit {
            namedRows("spectrum_rating", [(text("rating_all_ages"), ratings.allAges ?? 0),
                (text("rating_r18"), ratings.r18 ?? 0), (text("rating_r18g"), ratings.r18g ?? 0)])
        }
        if let buckets = value.popularity?.buckets {
            namedRows("spectrum_popularity", [(text("pop_under_100"), buckets.under100 ?? 0),
                (text("pop_100_999"), buckets.b100to999 ?? 0), (text("pop_1k_9k"), buckets.b1kTo9k ?? 0),
                (text("pop_over_10k"), buckets.over10k ?? 0)])
        }
        item("most_popular_work", value.popularity?.mostPopularWork)
        item("most_niche_work", value.popularity?.mostNicheWork)
        item("oldest_work", value.era?.oldestWork)
        namedRows("top_tools", (value.topTools ?? []).compactMap { tool in tool.name.map { ($0, tool.works ?? 0) } })
        namedRows("top_series", (value.topSeries ?? []).compactMap { series in series.title.map { ($0, series.works ?? 0) } })
        let years = (value.publicationYears ?? []).compactMap { row in row.year.map { (String($0), row.works ?? 0) } }
        if !years.isEmpty {
            YearReviewChart(title: text("spectrum_era"), labels: years.map(\.0), values: years.map(\.1))
        }
    }

    @ViewBuilder
    private func platform(_ value: YearInReviewPlatform?) -> some View {
        if let presence = value?.presence {
            Text(text("platform_presence_title")).font(.headline)
            Text(copy.format("year_review_presence_days_summary", String(presence.activeDays ?? 0), String(presence.bookmarkedDays ?? 0), String(presence.longestStreak ?? 0)))
        }
        if let search = value?.search {
            Text(text("platform_search_title")).font(.headline)
            metrics([("search_flows", search.totalFlows)])
            namedRows("search_top_queries", (search.topQueries ?? []).compactMap { row in row.query.map { ($0, row.count ?? 0) } })
        }
        if let translate = value?.translate {
            Text(text("platform_translate_title")).font(.headline)
            Text(copy.format("year_review_translate_summary", String(translate.requests ?? 0), String(translate.totalChars ?? 0)))
        }
        if let lists = value?.artlists {
            Text(text("platform_artlists_title")).font(.headline)
            Text(copy.format("year_review_artlists_summary", String(lists.createdCount ?? 0), String(lists.curatedWorks ?? 0), String(lists.savesReceived ?? 0)))
            if let top = lists.topArtlist, let id = top.id, let name = top.name { NavigationLink(name, value: AppRoute.artlistDetail(id)) }
        }
        if let member = value?.membership {
            Text(text("platform_companion_title")).font(.headline)
            if let plan = member.plan { Text(copy.format("year_review_member_plan_pill", plan.uppercased())) }
            if member.hasCloudBackup == true { Text(text("backup_pill")) }
            if member.referralInvited ?? 0 > 0 || member.referralRewardDays ?? 0 > 0 {
                Text(copy.format("year_review_referral_pill", String(member.referralInvited ?? 0), String(member.referralRewardDays ?? 0)))
            }
        }
    }

    private struct LibraryCounts {
        var publicWorks = 0
        var privateWorks = 0
        var publicAuthors = 0
        var privateAuthors = 0
        var works: Int { publicWorks + privateWorks }
        var authors: Int { publicAuthors + privateAuthors }
    }

    private func loadLibrary() async {
        let uid = owner
        guard uid > 0 else { return }
        let db = BookmarkMirrorDatabase.shared
        var summary = LibraryCounts()
        for shelf in BookmarkShelf.allOf(ownerUid: uid) {
            let count = (try? await db.countOf(shelfKey: shelf.key)) ?? 0
            switch (shelf.contentType, shelf.restrict) {
            case (.user, .public): summary.publicAuthors += count
            case (.user, .private): summary.privateAuthors += count
            case (_, .public): summary.publicWorks += count
            case (_, .private): summary.privateWorks += count
            }
        }
        if !Task.isCancelled, owner == uid { localLibrary = summary }
    }

    private func localDownloads(in report: YearInReviewReport) -> [DoneRecord] {
        DownloadManager.shared.done.filter { inPeriod($0.savedAt, report: report) }
    }

    private func localSearches(in report: YearInReviewReport) -> [SearchHistoryEntry] {
        SearchHistoryStore.shared.entries.filter { inPeriod($0.searchTime, report: report) }
    }

    private func inPeriod(_ date: Date, report: YearInReviewReport) -> Bool {
        guard let start = report.period?.startAt, let end = report.period?.asOf else { return false }
        let timestamp = date.timeIntervalSince1970 * 1000
        return timestamp >= Double(start) && timestamp <= Double(end)
    }

    private func comics(in report: YearInReviewReport) -> [ComicReadingStats] {
        guard let period = report.period, let start = period.startAt, let end = period.asOf else { return [] }
        return ComicReaderLocalStore.shared.stats.values.filter {
            $0.lastReadTime >= Double(start) / 1000 && $0.lastReadTime <= Double(end) / 1000
                && $0.firstReadTime >= Double(start) / 1000
        }
    }

    private func shareCard(_ report: YearInReviewReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Pixiv-Shaft").font(.headline)
            Text(copy.format("year_review_hero", String(report.year ?? 0))).font(.largeTitle.bold())
            metrics([("history_records", report.browsing?.records), ("active_days", report.browsing?.activeDays),
                     ("bookmarks", report.actions?.totals?.bookmark), ("downloads", report.actions?.totals?.download),
                     ("follows", report.actions?.totals?.follow)])
        }
        .padding(28).foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 24))
    }

    private func export(_ report: YearInReviewReport, save: Bool) {
        guard !renderCard else { return }
        renderCard = true
        let renderer = ImageRenderer(content: shareCard(report).frame(width: 420))
        renderer.scale = 3
        guard let image = renderer.uiImage else { renderCard = false; imageNotice = text("share_failed"); return }
        if save {
            Task {
                defer { renderCard = false }
                do { try await PhotoLibrarySaver.save(image); imageNotice = text("card_saved") }
                catch { imageNotice = text("share_failed") }
            }
        } else {
            share = ShareTarget(image: image)
            renderCard = false
        }
    }
}

private struct YearReviewSources<Value, Content: View>: View {
    let browsing: Value?
    let actions: Value?
    let copy: PlazaCopy
    @ViewBuilder let content: (Value) -> Content
    @State private var useActions = false

    var body: some View {
        if browsing != nil && actions != nil {
            Picker("", selection: $useActions) {
                Text(copy.text("year_review_tab_browsing")).tag(false)
                Text(copy.text("year_review_tab_bookmarks")).tag(true)
            }.pickerStyle(.segmented)
        }
        if let value = (useActions ? actions : browsing) ?? browsing ?? actions {
            content(value).id(useActions)
        }
    }
}

private struct YearReviewMonthChart: View {
    let months: [YearInReviewMonth]
    let copy: PlazaCopy
    @State private var mode = 0

    var body: some View {
        Picker(copy.text("year_review_monthly"), selection: $mode) {
            Text(copy.text("year_review_browsing")).tag(0)
            Text(copy.text("year_review_bookmarks")).tag(1)
            Text(copy.text("year_review_downloads")).tag(2)
        }.pickerStyle(.segmented)
        YearReviewChart(title: copy.text("year_review_monthly"), labels: months.map { String($0.month ?? 0) },
                        values: months.map { (mode == 0 ? $0.browsing : mode == 1 ? $0.actions?.bookmark : $0.actions?.download) ?? 0 })
            .id(mode)
    }
}

private struct YearReviewChart: View {
    let title: String
    let labels: [String]
    let values: [Int]
    @State private var selected: Int?

    var body: some View {
        VStack(alignment: .leading) {
            Text(title).font(.headline)
            Chart(values.indices, id: \.self) { index in
                BarMark(x: .value("Index", index), y: .value(title, values[index]))
                    .foregroundStyle(Theme.brand.opacity(selected == nil || selected == index ? 1 : 0.3))
                    .accessibilityLabel(labels[index])
            }
            .chartXAxis(.hidden)
            .chartXSelection(value: $selected)
            .frame(height: 150)
            if let selected, values.indices.contains(selected) {
                LabeledContent(labels[selected], value: values[selected].formatted()).font(.footnote.monospacedDigit())
            }
        }
    }
}

private struct YearReviewItemRow: View {
    let value: YearInReviewItem
    let id: Int64
    let label: String?
    @Environment(OnboardingStore.self) private var l10n
    @State private var mute = MuteStore.shared
    @State private var work: Illust?
    @State private var novel: Novel?
    private var allowed: Bool {
        switch value.type {
        case "illust", "manga", "ugoira":
            work.map { !mute.isIllustMuted($0.id) && !mute.filter([$0]).isEmpty } ?? false
        case "novel":
            novel.map { !mute.filter([$0]).isEmpty } ?? false
        case "user": true
        default: false
        }
    }
    private var route: AppRoute {
        value.type == "user" ? .userProfile(id) : value.type == "novel" ? .novelDetail(id) : .illustDetail(id)
    }
    var body: some View {
        Group {
            if allowed {
                NavigationLink(value: route) {
                    HStack(spacing: 12) {
                        if let thumbnail = value.thumbnailUrl.flatMap(URL.init(string:)), thumbnail.scheme == "https" {
                            PixivAsyncImage(url: thumbnail, showsProgress: false).frame(width: 54, height: 54).clipped()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            if let label { Text(label).font(.caption).foregroundStyle(.secondary) }
                            Text(value.title ?? value.name ?? String(id)).font(.headline)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }.frame(minHeight: 44)
                }.buttonStyle(.plain)
            }
        }
        .task(id: id) {
            let api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
            switch value.type {
            case "illust", "manga", "ugoira":
                work = try? await api.illustDetail(id).illust
            case "novel":
                novel = try? await api.novelDetail(id).novel
            default:
                break
            }
        }
    }
}
