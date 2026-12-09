import Foundation

struct YearInReviewReport: Decodable, Sendable {
    let version: Int?
    let year: Int?
    let period: YearInReviewPeriod?
    let sources: YearInReviewSources?
    let browsing: YearInReviewBrowsing?
    let actions: YearInReviewActions?
    let overlap: YearInReviewOverlap?
    let months: [YearInReviewMonth]?
    let tasteComparison: YearInReviewTasteComparison?
    let platform: YearInReviewPlatform?
    let appVersions: [YearInReviewAppVersion]?
}

struct YearInReviewPeriod: Decodable, Sendable {
    let asOf: Int64?
    let timeZone: String?
    let startAt: Int64?
    let endAtExclusive: Int64?
}

struct YearInReviewSources: Decodable, Sendable {
    let browsing: YearInReviewSource?
    let actions: YearInReviewSource?
    let platform: YearInReviewSource?
}

struct YearInReviewSource: Decodable, Sendable {
    let status: String?
    let truncated: Bool?
    let countedSince: Int64?
    let basis: String?
    let availableSince: Int64?
    let includedInstallations: Int?
    let excludedSharedInstallations: Int?
}

struct YearInReviewDayCount: Decodable, Sendable {
    let date: String?
    let count: Int?
}

struct YearInReviewTimeSlots: Decodable, Sendable {
    let dawn: Int?
    let morning: Int?
    let afternoon: Int?
    let evening: Int?
}

struct YearInReviewTypeCounts: Decodable, Sendable {
    let illust: Int?
    let manga: Int?
    let novel: Int?
    let user: Int?
}

struct YearInReviewWorkFormats: Decodable, Sendable {
    let illust: Int?
    let manga: Int?
    let ugoira: Int?
    let novel: Int?
}

struct YearInReviewAiSplit: Decodable, Sendable {
    let handDrawn: Int?
    let aiGenerated: Int?
    let unknown: Int?
}

struct YearInReviewRatingSplit: Decodable, Sendable {
    let allAges: Int?
    let r18: Int?
    let r18g: Int?
    let unknown: Int?
}

struct YearInReviewOrientationSplit: Decodable, Sendable {
    let portrait: Int?
    let landscape: Int?
    let square: Int?
    let unknown: Int?
}

struct YearInReviewPageStats: Decodable, Sendable {
    let singlePage: Int?
    let multiPage: Int?
    let totalPages: Int?
    let maxPages: Int?
    let longestWork: YearInReviewItem?
}

struct YearInReviewNovelStats: Decodable, Sendable {
    let count: Int?
    let totalChars: Int64?
    let maxChars: Int?
    let longestNovel: YearInReviewItem?
}

struct YearInReviewPopularityBuckets: Decodable, Sendable {
    let under100: Int?
    let b100to999: Int?
    let b1kTo9k: Int?
    let over10k: Int?
}

struct YearInReviewPopularity: Decodable, Sendable {
    let sampled: Int?
    let buckets: YearInReviewPopularityBuckets?
    let medianBookmarks: Int?
    let avgBookmarks: Int?
    let mostPopularWork: YearInReviewItem?
    let mostNicheWork: YearInReviewItem?
}

struct YearInReviewEra: Decodable, Sendable {
    let oldestYear: Int?
    let newestYear: Int?
    let currentYearWorks: Int?
    let classicWorks: Int?
    let oldestWork: YearInReviewItem?
}

struct YearInReviewNamedCount: Decodable, Sendable {
    let name: String?
    let works: Int?
}

struct YearInReviewSeriesStat: Decodable, Sendable {
    let id: Int64?
    let title: String?
    let type: String?
    let works: Int?
}

struct YearInReviewYearCount: Decodable, Sendable {
    let year: Int?
    let works: Int?
}

struct YearInReviewActivitySummary: Decodable, Sendable {
    let activeDays: Int?
    let longestStreak: Int?
    let longestStreakStart: String?
    let longestStreakEnd: String?
    let busiestDay: YearInReviewDayCount?
    let firstDay: String?
    let lastDay: String?
    let busiestHour: Int?
    let byHour: [Int]?
    let byWeekday: [Int]?
    let timeSlots: YearInReviewTimeSlots?
    let weekdayTotal: Int?
    let weekendTotal: Int?
    let weekdayDays: Int?
    let weekendDays: Int?
    let quarters: [Int]?
    let avgPerActiveDay: Double?
    let medianPerActiveDay: Int?
    let burstDays: Int?
    let daily: [YearInReviewDayCount]?
}

struct YearInReviewBrowsing: Decodable, Sendable {
    let records: Int?
    let activeDays: Int?
    let longestStreak: Int?
    let latest: YearInReviewItem?
    let mostRevisited: [YearInReviewItem]?
    let preferences: YearInReviewPreferences?
    let distinctWorks: Int?
    let distinctCreatorsViewed: Int?
    let totalRetainedViews: Int?
    let revisitedWorksCount: Int?
    let byType: YearInReviewTypeCounts?
    let longestStreakStart: String?
    let longestStreakEnd: String?
    let busiestDay: YearInReviewDayCount?
    let firstDay: String?
    let lastDay: String?
    let busiestHour: Int?
    let byHour: [Int]?
    let byWeekday: [Int]?
    let timeSlots: YearInReviewTimeSlots?
    let weekdayTotal: Int?
    let weekendTotal: Int?
    let weekdayDays: Int?
    let weekendDays: Int?
    let quarters: [Int]?
    let avgPerActiveDay: Double?
    let medianPerActiveDay: Int?
    let burstDays: Int?
    let daily: [YearInReviewDayCount]?
    let mostRevisitedCreators: [YearInReviewItem]?
}

struct YearInReviewActions: Decodable, Sendable {
    let totals: YearInReviewActionCounts?
    let firstBookmark: YearInReviewItem?
    let latestBookmark: YearInReviewItem?
    let preferences: YearInReviewPreferences?
    let bookmarkTypes: YearInReviewTypeCounts?
    let distinctBookmarkedWorks: Int?
    let distinctTargets: YearInReviewActionCounts?
    let bookmarkedAndDownloadedWorks: Int?
    let activeDays: Int?
    let longestStreak: Int?
    let longestStreakStart: String?
    let longestStreakEnd: String?
    let busiestDay: YearInReviewDayCount?
    let firstDay: String?
    let lastDay: String?
    let busiestHour: Int?
    let byHour: [Int]?
    let byWeekday: [Int]?
    let timeSlots: YearInReviewTimeSlots?
    let weekdayTotal: Int?
    let weekendTotal: Int?
    let weekdayDays: Int?
    let weekendDays: Int?
    let quarters: [Int]?
    let avgPerActiveDay: Double?
    let medianPerActiveDay: Int?
    let burstDays: Int?
    let daily: [YearInReviewDayCount]?
    let bookmarkActivity: YearInReviewActivitySummary?
}

struct YearInReviewActionCounts: Decodable, Sendable {
    let bookmark: Int?
    let unbookmark: Int?
    let download: Int?
    let follow: Int?
    let unfollow: Int?
}

struct YearInReviewItem: Decodable, Sendable {
    let type: String?
    let id: Int64?
    let title: String?
    let name: String?
    let retainedViewCount: Int?
    let thumbnailUrl: String?
    let at: Int64?
    let pageCount: Int?
    let textLength: Int?
    let totalBookmarks: Int?
    let createDate: String?
    let communityBookmarks: Int?
    let earlierThanPct: Int?
    let userAt: Int64?
}

struct YearInReviewPreferences: Decodable, Sendable {
    let topArtists: [YearInReviewArtist]?
    let topTags: [YearInReviewTag]?
    let sampledWorks: Int?
    let worksWithArtist: Int?
    let taggedWorks: Int?
    let publicationYears: [YearInReviewYearCount]?
    let workFormats: YearInReviewWorkFormats?
    let aiSplit: YearInReviewAiSplit?
    let ratingSplit: YearInReviewRatingSplit?
    let orientationSplit: YearInReviewOrientationSplit?
    let hdWorks: Int?
    let pages: YearInReviewPageStats?
    let novels: YearInReviewNovelStats?
    let popularity: YearInReviewPopularity?
    let era: YearInReviewEra?
    let topTools: [YearInReviewNamedCount]?
    let topSeries: [YearInReviewSeriesStat]?
}

struct YearInReviewArtist: Decodable, Sendable {
    let id: Int64?
    let name: String?
    let works: Int?
}

struct YearInReviewTag: Decodable, Sendable {
    let name: String?
    let translation: String?
    let works: Int?
}

struct YearInReviewOverlap: Decodable, Sendable {
    let browsedAndBookmarkedWorks: Int?
    let browsedAndDownloadedWorks: Int?
    let browsedAndFollowedCreators: Int?
}

struct YearInReviewSharedArtist: Decodable, Sendable {
    let id: Int64?
    let name: String?
    let browsedWorks: Int?
    let bookmarkedWorks: Int?
}

struct YearInReviewSharedTag: Decodable, Sendable {
    let name: String?
    let translation: String?
    let browsedWorks: Int?
    let bookmarkedWorks: Int?
}

struct YearInReviewTasteComparison: Decodable, Sendable {
    let sharedTopArtists: [YearInReviewSharedArtist]?
    let sharedTopTags: [YearInReviewSharedTag]?
    let browsedOnlyTags: [YearInReviewTag]?
    let bookmarkedOnlyTags: [YearInReviewTag]?
}

struct YearInReviewPlatform: Decodable, Sendable {
    let presence: YearInReviewPresence?
    let search: YearInReviewSearchPlatform?
    let translate: YearInReviewTranslatePlatform?
    let artlists: YearInReviewArtlistsPlatform?
    let membership: YearInReviewMembershipPlatform?
    let community: YearInReviewCommunityPlatform?
}

struct YearInReviewPresence: Decodable, Sendable {
    let activeDays: Int?
    let bookmarkedDays: Int?
    let longestStreak: Int?
    let longestStreakStart: String?
    let longestStreakEnd: String?
    let firstDay: String?
    let lastDay: String?
    let byWeekday: [Int]?
    let byMonth: [Int]?
    let countedSince: Int64?
}

struct YearInReviewQueryCount: Decodable, Sendable {
    let query: String?
    let count: Int?
}

struct YearInReviewSearchContentCounts: Decodable, Sendable {
    let illust: Int?
    let novel: Int?
}

struct YearInReviewSearchPlatform: Decodable, Sendable {
    let status: String?
    let truncated: Bool?
    let countedSince: Int64?
    let totalRequests: Int?
    let totalFlows: Int?
    let successRequests: Int?
    let cacheHits: Int?
    let firstPages: Int?
    let nextPages: Int?
    let maxFlowPages: Int?
    let avgDurationMs: Int?
    let byContent: YearInReviewSearchContentCounts?
    let activeDays: Int?
    let busiestHour: Int?
    let byHour: [Int]?
    let byWeekday: [Int]?
    let topQueries: [YearInReviewQueryCount]?
}

struct YearInReviewTranslatePlatform: Decodable, Sendable {
    let requests: Int?
    let successRequests: Int?
    let totalChars: Int64?
    let totalItems: Int?
    let maxCharsInOne: Int?
    let activeDays: Int?
    let topModel: String?
    let truncated: Bool?
    let countedSince: Int64?
}

struct YearInReviewTopArtlist: Decodable, Sendable {
    let id: Int64?
    let name: String?
    let workCount: Int?
    let saveCount: Int?
}

struct YearInReviewArtlistsPlatform: Decodable, Sendable {
    let createdCount: Int?
    let createdInYear: Int?
    let curatedWorks: Int?
    let curatedInYear: Int?
    let savesReceived: Int?
    let savedOthersCount: Int?
    let savedInYear: Int?
    let topArtlist: YearInReviewTopArtlist?
}

struct YearInReviewMembershipPlatform: Decodable, Sendable {
    let plan: String?
    let planStartedAt: Int64?
    let planExpiresAt: Int64?
    let afdianOrdersInYear: Int?
    let afdianMonthsInYear: Int?
    let referralInvited: Int?
    let referralQualified: Int?
    let referralRetained: Int?
    let referralRewardDays: Int?
    let hasCloudBackup: Bool?
    let backupUpdatedAt: Int64?
}

struct YearInReviewCommunityPlatform: Decodable, Sendable {
    let sampledWorks: Int?
    let matchedWorks: Int?
    let totalCommunityBookmarks: Int?
    let mostResonantWork: YearInReviewItem?
    let earlyDiscoveryWork: YearInReviewItem?
    let rareGemWork: YearInReviewItem?
}

struct YearInReviewAppVersion: Decodable, Sendable {
    let version: String?
    let count: Int?
}

struct YearInReviewMonth: Decodable, Sendable {
    let month: Int?
    let browsing: Int?
    let actions: YearInReviewActionCounts?
}
