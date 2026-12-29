import XCTest
import SwiftUI
import UIKit
@testable import Shaft_iOS

final class DrawerAndTransitionTests: XCTestCase {

    // MARK: - Module 4: DrawerCustomization (1:1 port of Android DrawerCustomizationTest.kt)

    private let fullGates = DrawerGates(
        loggedIn: true,
        isLite: false,
        isDebug: false,
        discoveryReady: true,
        referralEnabled: true,
        feedbackEnabled: true
    )

    private let liteGates = DrawerGates(
        loggedIn: true,
        isLite: true,
        isDebug: false,
        discoveryReady: true,
        referralEnabled: true,
        feedbackEnabled: true
    )

    private let loggedOutGates = DrawerGates(
        loggedIn: false,
        isLite: false,
        isDebug: false,
        discoveryReady: false,
        referralEnabled: false,
        feedbackEnabled: false
    )

    func testAllAllowedEntriesAppearExactlyOnceAcrossLayoutBuckets() {
        let base = DrawerCustomization.default
        for gates in [fullGates, liteGates, loggedOutGates] {
            let layout = base.layout(gates: gates)
            let flat = layout.quick + layout.sections.flatMap(\.entries) + layout.hidden
            let expected = Set(DrawerEntry.allCases.filter { gates.allows($0) })
            XCTAssertEqual(flat.count, Set(flat).count, "Duplicate entries in layout for gates \(gates)")
            XCTAssertEqual(Set(flat), expected, "Missing or extra entries in layout for gates \(gates)")
        }
    }

    func testLiteGateHidesUsageExperimentalAndRestrictedEntries() {
        let layout = DrawerCustomization.default.layout(gates: liteGates)
        let visible = Set(layout.quick + layout.sections.flatMap(\.entries))
        XCTAssertFalse(visible.contains(.usage))
        XCTAssertFalse(visible.contains(.loginInvite))
        XCTAssertFalse(visible.contains(.referral))
        XCTAssertFalse(visible.contains(.discovery))
        XCTAssertFalse(visible.contains(.localNovel))
        XCTAssertFalse(visible.contains(.networkTest))
        XCTAssertFalse(visible.contains(.publishIllust))
        XCTAssertFalse(visible.contains(.developerFeedback))
        XCTAssertTrue(visible.contains(.illustBookmarks))
        XCTAssertTrue(visible.contains(.folders))
        XCTAssertTrue(visible.contains(.settings))
    }

    func testHideAndShowRestoresOriginalSectionSlot() {
        let c1 = DrawerCustomization.default.hide(.folders)
        XCTAssertTrue(c1.isCustomized)
        let l1 = c1.layout(gates: fullGates)
        XCTAssertTrue(l1.hidden.contains(.folders))
        XCTAssertFalse(l1.sections.flatMap(\.entries).contains(.folders))

        let c2 = c1.show(.folders)
        XCTAssertEqual(c2, .default)
        let mineBefore = DrawerCustomization.default.layout(gates: fullGates).sections.first(where: { $0.section == .mine })?.entries
        let mineAfter = c2.layout(gates: fullGates).sections.first(where: { $0.section == .mine })?.entries
        XCTAssertEqual(mineAfter, mineBefore)
    }

    func testHidingPinnedQuickEntryRemovesFromQuickAndShowReturnsToSection() {
        let c1 = DrawerCustomization.default.hide(.history)
        let l1 = c1.layout(gates: fullGates)
        XCTAssertFalse(l1.quick.contains(.history))
        XCTAssertTrue(l1.hidden.contains(.history))

        let c2 = c1.show(.history)
        let l2 = c2.layout(gates: fullGates)
        XCTAssertFalse(l2.quick.contains(.history), "Restoring a hidden item that was removed from quick returns it to its section")
        XCTAssertTrue(l2.sections.first(where: { $0.section == .records })?.entries.contains(.history) == true)
    }

    func testExplicitEmptyQuickSurvivesEncodeDecodeDifferentlyFromNilDefault() {
        var cleared = DrawerCustomization.default
        for entry in DrawerCustomization.defaultQuick {
            cleared = cleared.unpin(entry)
        }
        XCTAssertEqual(cleared.quick, [])
        XCTAssertTrue(cleared.isCustomized)

        let raw = cleared.encode()
        XCTAssertFalse(raw.isEmpty)
        let decoded = DrawerCustomization.decode(raw)
        XCTAssertEqual(decoded.quick, [])
        XCTAssertTrue(decoded.layout(gates: fullGates).quick.isEmpty)
        XCTAssertEqual(decoded, cleared)

        // Default encodes to empty string
        XCTAssertEqual(DrawerCustomization.default.encode(), "")
        XCTAssertEqual(DrawerCustomization.decode(""), .default)
    }

    func testSectionReorderPreservesInvisiblePinnedAndHiddenSlotsAndNormalizesBack() {
        let base = DrawerCustomization.default.hide(.snapshots)
        let recordsVisible = base.layout(gates: fullGates).sections.first(where: { $0.section == .records })?.entries ?? []
        // `.history` & `.downloads` are pinned, `.snapshots` is hidden -> visible are notifications, muted, eventHistory
        XCTAssertEqual(recordsVisible, [.notifications, .muted, .eventHistory])

        let reordered = base.reorderSection(.records, visible: [.eventHistory, .notifications, .muted])
        XCTAssertEqual(
            reordered.layout(gates: fullGates).sections.first(where: { $0.section == .records })?.entries,
            [.eventHistory, .notifications, .muted]
        )

        // Restoring hidden `.snapshots` keeps it at its original slot before the reordered block
        let afterShow = reordered.show(.snapshots)
        let order = afterShow.orderOf(.records)
        XCTAssertEqual(order[0], .history)
        XCTAssertEqual(order[1], .downloads)
        XCTAssertEqual(order[2], .snapshots)
        XCTAssertEqual(Array(order[3...]), [.eventHistory, .notifications, .muted])

        // Reordering back to default normalizes away the `order` map entry
        let restored = afterShow.reorderSection(.records, visible: [.snapshots, .notifications, .muted, .eventHistory])
        XCTAssertEqual(restored, .default)
        XCTAssertEqual(restored.encode(), "")
    }

    func testForwardCompatibilityAnchorsNewEntriesAfterDefaultPredecessor() {
        // Legacy saved order of `.records` without `.snapshots` (simulating a newer app version adding `.snapshots`)
        let legacyJSON = #"{"order":{"records":["event_history","history","downloads","notifications","muted"]}}"#
        let decoded = DrawerCustomization.decode(legacyJSON)
        let resolved = decoded.orderOf(.records)
        // Default predecessor of `.snapshots` in `.records` is `.downloads`, so `.snapshots` anchors immediately after `.downloads`
        XCTAssertEqual(resolved, [.eventHistory, .history, .downloads, .snapshots, .notifications, .muted])
    }

    func testGateRecoveryPreservesPinnedSlotOrder() {
        let pinnedDiscovery = DrawerCustomization.default.pin(.discovery).reorderQuick([
            .illustBookmarks, .discovery, .history, .downloads, .settings
        ])
        let withoutDiscovery = DrawerGates(loggedIn: true, discoveryReady: false)
        XCTAssertEqual(pinnedDiscovery.layout(gates: withoutDiscovery).quick, [.illustBookmarks, .history, .downloads, .settings])

        // Reorder visible quick while discovery is gated off -> discovery keeps slot 1!
        let swapped = pinnedDiscovery.reorderQuick([.history, .illustBookmarks, .downloads, .settings])
        let recovered = swapped.layout(gates: fullGates).quick
        XCTAssertEqual(recovered, [.history, .discovery, .illustBookmarks, .downloads, .settings])
    }

    func testCorruptJsonAndUnknownKeysDegradeGracefully() {
        XCTAssertEqual(DrawerCustomization.decode("{broken json"), .default)
        XCTAssertEqual(DrawerCustomization.decode("null"), .default)
        let mixed = #"{"quick":["illust_bookmarks","future_unknown_key","settings","illust_bookmarks"],"hidden":["unknown_h","muted"],"order":{"others":["about","bogus","publish_illust","settings"]}}"#
        let decoded = DrawerCustomization.decode(mixed)
        XCTAssertEqual(decoded.quick, [.illustBookmarks, .settings])
        XCTAssertEqual(decoded.hidden, [.muted])
        // Cross-section entry `publish_illust` ignored in `others` order; missing defaults inserted via anchor rule
        let others = decoded.orderOf(.others)
        XCTAssertEqual(Set(others), Set(DrawerEntry.defaults(of: .others)))
        XCTAssertEqual(others.count, DrawerEntry.defaults(of: .others).count)
    }

    func testMoveByAccessibilityStepAdjustsQuickAndSectionCleanly() {
        let movedQuick = DrawerCustomization.default.moveBy(.history, delta: -1, gates: fullGates)
        XCTAssertEqual(movedQuick.layout(gates: fullGates).quick.prefix(2), [.history, .illustBookmarks])

        // Moving first quick item up is a no-op
        let clamped = movedQuick.moveBy(.history, delta: -1, gates: fullGates)
        XCTAssertEqual(clamped, movedQuick)

        let movedSec = DrawerCustomization.default.moveBy(.novelBookmarks, delta: -1, gates: fullGates)
        let mine = movedSec.layout(gates: fullGates).sections.first(where: { $0.section == .mine })?.entries ?? []
        XCTAssertEqual(Array(mine.prefix(2)), [.novelBookmarks, .publishIllust])
    }

    func testPersistenceKeysContractMatchesAndroidExactly() {
        XCTAssertEqual(DrawerSection.allCases.map(\.key), [
            "mine", "usage", "records", "others", "experimental", "contact"
        ])
        XCTAssertEqual(DrawerEntry.allCases.count, 32)
        XCTAssertEqual(DrawerEntry.allCases.map(\.key), [
            "publish_illust", "illust_bookmarks", "novel_bookmarks", "watch_later",
            "artlists", "folders", "pinned_content", "feature_list",
            "watchlist", "novel_markers", "following", "fans", "community_follows",
            "usage", "login_invite", "referral",
            "history", "downloads", "snapshots", "notifications", "muted", "event_history",
            "settings", "qr_login", "ai_upscale", "local_manga_translate", "reverse_search", "about",
            "discovery", "local_novel", "network_test",
            "developer_feedback",
        ])
    }

    @MainActor
    func testDrawerMenuStorePersistsSkipsNoOpWritesAndReloadsFromBackup() {
        var rawStorage = ""
        var writeCount = 0
        let store = DrawerMenuStore(
            readRaw: { rawStorage },
            writeRaw: {
                rawStorage = $0
                writeCount += 1
            }
        )
        XCTAssertEqual(store.customization, .default)

        // Pinning an already pinned entry is a no-op -> 0 writes
        XCTAssertFalse(store.update { $0.pin(.illustBookmarks) })
        XCTAssertEqual(writeCount, 0)

        // Pinning a new entry persists JSON
        XCTAssertTrue(store.update { $0.pin(.folders) })
        XCTAssertEqual(writeCount, 1)
        XCTAssertTrue(rawStorage.contains("folders"))

        // Simulate external backup restore changing rawStorage
        rawStorage = #"{"hidden":["muted","about"]}"#
        store.reload()
        XCTAssertEqual(store.customization.hidden, [.muted, .about])

        // Reset clears back to empty string
        store.reset()
        XCTAssertEqual(store.customization, .default)
        XCTAssertEqual(rawStorage, "")
    }

    func testDrawerStringsSevenLocalesComplete() {
        let table = DrawerCopy.bundledTable
        let locales = ["zh-Hans", "zh-Hant", "en", "ja", "ko", "ru", "tr"]
        let expectedKeys = [
            "drawer_customize", "drawer_customize_title", "drawer_customize_desc",
            "drawer_customize_done", "drawer_customize_hint", "drawer_quick_empty",
            "drawer_quick_full", "drawer_section_hidden", "drawer_hidden_empty",
            "drawer_reset_message", "drawer_reset_default",
            "drawer_cd_hide", "drawer_cd_show", "drawer_cd_pin", "drawer_cd_unpin",
            "me_section_quick", "drawer_section_mine", "drawer_section_usage",
            "drawer_section_records", "the_others", "experimental_section",
            "drawer_section_contact_developer", "drawer_developer_feedback",
            "secure_dns_move_up", "secure_dns_move_down",
        ]
        for loc in locales {
            let entries = table[loc]
            XCTAssertNotNil(entries, "Missing locale \(loc) in drawer-strings.json")
            for key in expectedKeys {
                let val = entries?[key] ?? ""
                XCTAssertFalse(val.isEmpty, "Missing/empty key \(key) for locale \(loc)")
            }
        }
    }

    // MARK: - Module 5: DetailTransitionStyle & DetailTransitionMath (1:1 port of Android IllustDetailPageTransformerTest.kt)

    func testTransitionStylesContractIdsAndFlags() {
        XCTAssertEqual(IllustDetailTransitionStyle.allCases.map(\.id), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(IllustDetailTransitionStyle.fromId(0), .melt)
        XCTAssertEqual(IllustDetailTransitionStyle.fromId(3), .pageCurl)
        XCTAssertEqual(IllustDetailTransitionStyle.fromId(5), .none)
        XCTAssertEqual(IllustDetailTransitionStyle.fromId(999), .melt)
        XCTAssertEqual(IllustDetailTransitionStyle.fromId(-1), .melt)

        XCTAssertEqual(IllustDetailTransitionStyle.melt.next, .prism)
        XCTAssertEqual(IllustDetailTransitionStyle.none.next, .melt)

        for style in IllustDetailTransitionStyle.allCases {
            XCTAssertEqual(style.leftOnTop, style == .pageCurl)
            XCTAssertEqual(style.usesShader, style != .none)
            if style.usesShader {
                XCTAssertNotNil(style.metalFunctionName)
            } else {
                XCTAssertNil(style.metalFunctionName)
            }
        }
    }

    func testTransitionMathSmoothstepSubpixelEpsilonAndActiveBounds() {
        // Smoothstep endpoints & monotonic midpoint
        XCTAssertEqual(DetailTransitionMath.smoothstep(-0.5), 0, accuracy: 1e-6)
        XCTAssertEqual(DetailTransitionMath.smoothstep(0), 0, accuracy: 1e-6)
        XCTAssertEqual(DetailTransitionMath.smoothstep(0.5), 0.5, accuracy: 1e-6)
        XCTAssertEqual(DetailTransitionMath.smoothstep(1), 1, accuracy: 1e-6)
        XCTAssertEqual(DetailTransitionMath.smoothstep(2), 1, accuracy: 1e-6)
        XCTAssertLessThan(DetailTransitionMath.smoothstep(0.25), 0.25)
        XCTAssertGreaterThan(DetailTransitionMath.smoothstep(0.75), 0.75)

        // Subpixel restEpsilon on 2400px tablet: 2px displacement (2/2400 = 0.00083) MUST stay active!
        let tabletWidth: Float = 2400
        let eps = DetailTransitionMath.restEpsilon(width: tabletWidth)
        XCTAssertEqual(eps, 0.25 / 2400, accuracy: 1e-7)
        XCTAssertTrue(DetailTransitionMath.isTransitionActive(progress: 2.0 / 2400.0, width: tabletWidth))
        XCTAssertFalse(DetailTransitionMath.isTransitionActive(progress: 0.1 / 2400.0, width: tabletWidth))
        XCTAssertFalse(DetailTransitionMath.isTransitionActive(progress: 0.0, width: 393))
        XCTAssertFalse(DetailTransitionMath.isTransitionActive(progress: 1.0, width: 393))
        XCTAssertFalse(DetailTransitionMath.isTransitionActive(progress: .nan, width: 393))
        XCTAssertFalse(DetailTransitionMath.isTransitionActive(progress: .infinity, width: 393))
        XCTAssertFalse(DetailTransitionMath.isTransitionActive(progress: 0.5, width: 0))
    }

    func testLayerRolesAndReducedMotionAlphasMatchStackingContract() {
        let meltRoles = DetailTransitionMath.layerRoles(style: .melt)
        XCTAssertFalse(meltRoles.leftOnTop)
        XCTAssertEqual(meltRoles.leftRole, 0.0)
        XCTAssertEqual(meltRoles.rightRole, 1.0)

        let curlRoles = DetailTransitionMath.layerRoles(style: .pageCurl)
        XCTAssertTrue(curlRoles.leftOnTop)
        XCTAssertEqual(curlRoles.leftRole, 1.0)
        XCTAssertEqual(curlRoles.rightRole, 0.0)

        let meltAlphas = DetailTransitionMath.reducedMotionAlphas(style: .melt, progress: 0.5)
        XCTAssertEqual(meltAlphas.left, 1.0, accuracy: 1e-6)
        XCTAssertEqual(meltAlphas.right, 0.5, accuracy: 1e-6)

        let curlAlphas = DetailTransitionMath.reducedMotionAlphas(style: .pageCurl, progress: 0.5)
        XCTAssertEqual(curlAlphas.left, 0.5, accuracy: 1e-6)
        XCTAssertEqual(curlAlphas.right, 1.0, accuracy: 1e-6)
    }

    func testComputePhaseIsDeterministicAndWrapsCleanly() {
        let p0 = DetailTransitionMath.computePhase(pairIndex: 5, elapsedSeconds: 10)
        let p0Wrap = DetailTransitionMath.computePhase(pairIndex: 5, elapsedSeconds: 3610)
        XCTAssertEqual(p0, p0Wrap, accuracy: 1e-4)

        let pA = DetailTransitionMath.computePhase(pairIndex: 1, elapsedSeconds: 0)
        let pB = DetailTransitionMath.computePhase(pairIndex: 2, elapsedSeconds: 0)
        XCTAssertNotEqual(pA, pB)
    }

    func testTransitionStringsSevenLocalesComplete() {
        let table = DetailTransitionCopy.bundledTable
        let locales = ["zh-Hans", "zh-Hant", "en", "ja", "ko", "ru", "tr"]
        let expectedKeys = [
            "detail_page_transform_title", "detail_page_transform_menu", "detail_page_transform_hint",
            "detail_page_transform_help_desc",
            "detail_page_transform_melt", "detail_page_transform_melt_desc",
            "detail_page_transform_prism", "detail_page_transform_prism_desc",
            "detail_page_transform_ripple", "detail_page_transform_ripple_desc",
            "detail_page_transform_page_curl", "detail_page_transform_page_curl_desc",
            "detail_page_transform_luma_bloom", "detail_page_transform_luma_bloom_desc",
            "detail_page_transform_none", "detail_page_transform_none_desc",
        ]
        for loc in locales {
            let entries = table[loc]
            XCTAssertNotNil(entries, "Missing locale \(loc) in detail-transition-strings.json")
            for key in expectedKeys {
                let val = entries?[key] ?? ""
                XCTAssertFalse(val.isEmpty, "Missing/empty key \(key) for locale \(loc)")
            }
            let hint = entries?["detail_page_transform_hint"] ?? ""
            XCTAssertFalse(hint.localizedCaseInsensitiveContains("Android"), "Hint for \(loc) should reference iOS Metal, not Android: \(hint)")
            XCTAssertTrue(hint.localizedCaseInsensitiveContains("Metal"), "Hint for \(loc) should reference Metal: \(hint)")
        }
        let zhMenu = DetailTransitionCopy(tag: "zh-Hans").menuLabel(for: .pageCurl)
        XCTAssertTrue(zhMenu.contains("仿真卷页"), "Unexpected zh menu label: \(zhMenu)")

        // Regression: badged notifications route directly to communityInbox when unread > 0
        XCTAssertEqual(DrawerEntry.notifications.route(userId: 1001, hasCommunityUnread: true), .communityInbox)
        XCTAssertEqual(DrawerEntry.notifications.route(userId: 1001, hasCommunityUnread: false), .notifications)

        // Regression: IllustDetailPagerRoute O(1) equality distinguishes index & target
        let illustA = try! JSONDecoder().decode(Illust.self, from: Data(#"{"id":101}"#.utf8))
        let illustB = try! JSONDecoder().decode(Illust.self, from: Data(#"{"id":202}"#.utf8))
        let r0 = IllustDetailPagerRoute(illusts: [illustA, illustB], initialIndex: 0)
        let r1 = IllustDetailPagerRoute(illusts: [illustA, illustB], initialIndex: 1)
        let r0Copy = IllustDetailPagerRoute(illusts: [illustA, illustB], initialIndex: 0)
        XCTAssertEqual(r0, r0Copy)
        XCTAssertEqual(r0.hashValue, r0Copy.hashValue)
        XCTAssertNotEqual(r0, r1)

        var mod = DetailTransitionShaderModifier(
            style: .melt,
            size: CGSize(width: 393, height: 852),
            progress: 0.25,
            role: 1.0,
            phase: 1.0,
            isDark: true,
            reduceMotion: false
        )
        mod.animatableData = 0.72
        XCTAssertEqual(mod.progress, 0.72, accuracy: 1e-5)
    }

    // MARK: - Visual Snapshot Verification (Headless iOS 26.5 Simulator GPU Rendering)

    @MainActor
    func testVisualSnapshotsDrawerAndAllMetalShaders() {
        let onboarding = OnboardingStore()
        onboarding.apply(tag: "zh-Hans")

        let sampleUser = PixivOAuthUser(
            id: 31_660_292,
            name: "CeuiLiSA",
            account: "meppoi",
            isPremium: true
        )

        // Seed a realistic customized store with 1 hidden item so Edit Mode shows both Quick, Sections, Hidden & Reset
        var seededRaw = DrawerCustomization.default
            .pin(.folders)
            .hide(.eventHistory)
            .encode()
        let testStore = DrawerMenuStore(
            readRaw: { seededRaw },
            writeRaw: { seededRaw = $0 }
        )

        // 1. Redesigned Home Drawer — Browse Mode (Light & Dark, exact 296pt width)
        attachSnapshot(
            HomeDrawer(
                user: sampleUser,
                accountInfo: nil,
                onSelect: { _ in },
                onDismiss: {},
                store: testStore,
                initialEditing: false
            )
            .background(Theme.v3Bg)
            .environment(onboarding),
            name: "drawer-browse-light",
            size: CGSize(width: 296, height: 852),
            style: .light
        )

        attachSnapshot(
            HomeDrawer(
                user: sampleUser,
                accountInfo: nil,
                onSelect: { _ in },
                onDismiss: {},
                store: testStore,
                initialEditing: false
            )
            .background(Theme.v3Bg)
            .environment(onboarding),
            name: "drawer-browse-dark",
            size: CGSize(width: 296, height: 852),
            style: .dark
        )

        // 2. Redesigned Home Drawer — Edit Mode (Light & Dark, showing zero-jump edit bar, quick counter, pins & handles)
        attachSnapshot(
            HomeDrawer(
                user: sampleUser,
                accountInfo: nil,
                onSelect: { _ in },
                onDismiss: {},
                store: testStore,
                initialEditing: true
            )
            .background(Theme.v3Bg)
            .environment(onboarding),
            name: "drawer-edit-light",
            size: CGSize(width: 296, height: 852),
            style: .light
        )

        attachSnapshot(
            HomeDrawer(
                user: sampleUser,
                accountInfo: nil,
                onSelect: { _ in },
                onDismiss: {},
                store: testStore,
                initialEditing: true
            )
            .background(Theme.v3Bg)
            .environment(onboarding),
            name: "drawer-edit-dark",
            size: CGSize(width: 296, height: 852),
            style: .dark
        )

        // 3. Standalone Settings "Customize Drawer" Page (Light)
        attachSnapshot(
            NavigationStack {
                DrawerCustomizeView(user: sampleUser, store: testStore)
            }
            .environment(onboarding),
            name: "drawer-customize-standalone-light",
            size: CGSize(width: 393, height: 852),
            style: .light
        )

        // 4. Detail Transition Picker Sheet (Dark & Light, showing live GPU Metal banner + 6 radio rows)
        AppSettingsStore.shared.detailPageTransformerType = IllustDetailTransitionStyle.melt.id
        attachSnapshot(
            DetailTransitionPickerSheet(fixedPreviewProgress: 0.46)
                .environment(onboarding),
            name: "transition-picker-sheet-dark",
            size: CGSize(width: 393, height: 740),
            style: .dark
        )

        attachSnapshot(
            DetailTransitionPickerSheet(fixedPreviewProgress: 0.46)
                .environment(onboarding),
            name: "transition-picker-sheet-light",
            size: CGSize(width: 393, height: 740),
            style: .light
        )

        // 5. All 5 Metal Shaders + Native Slide Showcase Grid rendered on real GPU at progress = 0.45 (Dark)
        let transitionCopy = DetailTransitionCopy(tag: "zh-Hans")
        let shaderGrid = VStack(spacing: 12) {
            Text("Metal Page Transition Shaders (progress = 0.45)")
                .font(.montserratExtraBold(15))
                .foregroundStyle(Theme.v3Text1)
            ForEach(IllustDetailTransitionStyle.allCases) { style in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("\(style.id). \(transitionCopy(style.titleKey))")
                            .font(.montserratBold(13))
                            .foregroundStyle(Theme.v3Text1)
                        Spacer()
                        Text(style.metalFunctionName ?? "nativeSlide")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.v3Text2)
                    }
                    DetailTransitionLivePreviewStage(style: style, fixedProgress: 0.45)
                        .frame(height: 118)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
                        )
                }
            }
        }
        .padding(16)
        .background(Theme.v3Bg)
        .environment(onboarding)

        attachSnapshot(
            shaderGrid,
            name: "transition-metal-grid-dark",
            size: CGSize(width: 393, height: 940),
            style: .dark
        )
    }

    // MARK: - Snapshot Helper

    @MainActor
    private func attachSnapshot<V: View>(
        _ view: V,
        name: String,
        size: CGSize,
        style: UIUserInterfaceStyle
    ) {
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = style
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = style == .dark
            ? UIColor(red: 8 / 255, green: 8 / 255, blue: 12 / 255, alpha: 1)
            : UIColor(red: 250 / 255, green: 250 / 255, blue: 250 / 255, alpha: 1)

        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.20))

        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        window.isHidden = true
    }

    @MainActor
    func testSwipeBackGestureDelegatePrioritizesEdgePopOverInnerPagersAndScrollViews() {
        let root = UIViewController()
        let pushed = UIViewController()
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        pushed.view.addSubview(scrollView)
        let customPan = UIPanGestureRecognizer()
        let customSwipe = UISwipeGestureRecognizer()
        let tap = UITapGestureRecognizer()
        let longPress = UILongPressGestureRecognizer()
        let childEdge = UIScreenEdgePanGestureRecognizer()
        for g in [customPan, customSwipe, tap, longPress, childEdge] {
            pushed.view.addGestureRecognizer(g)
        }

        let nav = UINavigationController(rootViewController: root)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = nav
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        defer { window.isHidden = true }

        let pop = try! XCTUnwrap(nav.interactivePopGestureRecognizer)
        let delegate = SwipeBackGestureDelegate.shared
        pop.delegate = delegate

        // Root screen (count == 1): pop cannot begin and must never delay inner gestures.
        XCTAssertFalse(delegate.gestureRecognizerShouldBegin(pop))
        XCTAssertFalse(delegate.gestureRecognizer(pop, shouldBeRequiredToFailBy: scrollView.panGestureRecognizer))

        // Pushed screen (count == 2): pop can begin and takes priority over inner scroll/pan/swipe,
        // while leaving taps, long presses, sibling nav gestures, and other edge gestures untouched.
        nav.pushViewController(pushed, animated: false)
        nav.view.setNeedsLayout()
        nav.view.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertTrue(pushed.view.isDescendant(of: nav.view))

        XCTAssertTrue(delegate.gestureRecognizerShouldBegin(pop))
        XCTAssertTrue(delegate.gestureRecognizer(pop, shouldBeRequiredToFailBy: scrollView.panGestureRecognizer))
        XCTAssertTrue(delegate.gestureRecognizer(pop, shouldBeRequiredToFailBy: customPan))
        XCTAssertTrue(delegate.gestureRecognizer(pop, shouldBeRequiredToFailBy: customSwipe))
        XCTAssertFalse(delegate.gestureRecognizer(pop, shouldBeRequiredToFailBy: tap))
        XCTAssertFalse(delegate.gestureRecognizer(pop, shouldBeRequiredToFailBy: longPress))
        XCTAssertFalse(delegate.gestureRecognizer(pop, shouldBeRequiredToFailBy: childEdge))

        if #available(iOS 26.0, *), let contentPop = nav.interactiveContentPopGestureRecognizer {
            XCTAssertFalse(delegate.gestureRecognizer(pop, shouldBeRequiredToFailBy: contentPop))
        }

        // Modal-in-presentation blocks interactive pop and stops delaying inner gestures.
        pushed.isModalInPresentation = true
        XCTAssertFalse(delegate.gestureRecognizerShouldBegin(pop))
        XCTAssertFalse(delegate.gestureRecognizer(pop, shouldBeRequiredToFailBy: scrollView.panGestureRecognizer))
    }
}
