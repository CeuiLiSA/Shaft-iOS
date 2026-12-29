import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 抽屉 & 设置「自定义侧边栏」共用的核心菜单列表组件（1:1 移植自 Android `DrawerCells.kt` + `DrawerMenuListView.kt`）。
///
/// - 顶部 2 列（大字 1 列）常用 Bento 快捷磁贴卡：30pt 异形 `10/10/10/4` 圆角图标块 + 标题 + `NEW` 圆点 / 红底未读数，
///   编辑态显示减号移出常用，支持拖拽排序与上/下移；
/// - 下方 6 大分组连通分段卡片（外圆角 20pt / 内圆角 5pt / 2pt 间距）：浏览态点击直达、长按原地进入编辑；
///   编辑态行首滑出隐藏按钮、行尾滑出图钉固定按钮与拖动手柄；
/// - 编辑态底部显示「已隐藏」恢复区与「恢复默认」危险胶囊（仅在有自定义改动时出现）。
struct DrawerMenuListContent: View {
    let user: PixivOAuthUser?
    let gates: DrawerGates
    let unreadCount: Int
    @Binding var editing: Bool
    var store: DrawerMenuStore = .shared
    var showCustomizeEntry: Bool = true
    var revealProgress: Double = 1.0
    var onOpen: ((DrawerEntry) -> Void)? = nil

    @State private var draggedEntry: DrawerEntry? = nil
    @State private var showResetConfirm = false
    @State private var toastMessage: String? = nil

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var copy: DrawerCopy { DrawerCopy(tag: l10n.activeTag) }
    private var singleColumnQuick: Bool { dynamicTypeSize >= .accessibility2 }

    var body: some View {
        let layout = store.customization.layout(gates: gates)
        let customized = store.customization.isCustomized

        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // 1. Quick Access Bento Section
                    if editing || !layout.quick.isEmpty {
                        quickHeader(pinned: layout.quick.count)
                        if layout.quick.isEmpty {
                            dashedHint(copy("drawer_quick_empty"))
                                .padding(.top, 6)
                        } else {
                            quickGrid(layout.quick)
                                .padding(.top, 4)
                        }
                    }

                    // 2. Connected Segmented Sections
                    ForEach(layout.sections) { section in
                        sectionHeader(section.section.title(l10n: l10n, copy: copy))
                            .padding(.top, 16)
                            .padding(.bottom, 6)
                        VStack(spacing: 2) {
                            ForEach(Array(section.entries.enumerated()), id: \.element) { idx, entry in
                                drawerRow(
                                    entry: entry,
                                    index: idx,
                                    total: section.entries.count,
                                    hidden: false,
                                    sectionEntries: section.entries
                                )
                            }
                        }
                    }

                    // 3. Hidden Section & Reset (Edit Mode) or Fallback Customize Row (Browse Mode when quick cleared)
                    if editing {
                        HStack(spacing: 6) {
                            Text(copy("drawer_section_hidden"))
                                .font(.montserratBold(13))
                                .foregroundStyle(Theme.v3TextAccent)
                            if !layout.hidden.isEmpty {
                                Text("(\(layout.hidden.count))")
                                    .font(.montserratMedium(12))
                                    .foregroundStyle(Theme.v3Text2)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, 18)
                        .padding(.bottom, 6)

                        if layout.hidden.isEmpty {
                            dashedHint(copy("drawer_hidden_empty"))
                        } else {
                            VStack(spacing: 2) {
                                ForEach(Array(layout.hidden.enumerated()), id: \.element) { idx, entry in
                                    drawerRow(
                                        entry: entry,
                                        index: idx,
                                        total: layout.hidden.count,
                                        hidden: true,
                                        sectionEntries: layout.hidden
                                    )
                                }
                            }
                        }

                        if customized {
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                showResetConfirm = true
                            } label: {
                                Text(copy("drawer_reset_default"))
                                    .font(.montserratSemiBold(14))
                                    .foregroundStyle(Theme.v3Danger)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .background(Theme.v3Danger.opacity(0.11), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Theme.v3Danger.opacity(0.24), lineWidth: 0.75))
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 18)
                        }
                    } else if layout.quick.isEmpty && showCustomizeEntry {
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.spring(duration: 0.28, bounce: 0.2)) {
                                editing = true
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image("drawer-customize")
                                    .renderingMode(.template)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 18, height: 18)
                                Text(copy("drawer_customize_title"))
                                    .font(.montserratSemiBold(14))
                            }
                            .foregroundStyle(Theme.v3TextAccent)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Theme.brand.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 16)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)

            if let toastMessage {
                Text(toastMessage)
                    .font(.montserratSemiBold(12.5))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color(hex: 0x1A1A2E).opacity(0.92), in: Capsule())
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onChange(of: editing) { _, nowEditing in
            if !nowEditing { draggedEntry = nil }
        }
        .alert(copy("drawer_reset_default"), isPresented: $showResetConfirm) {
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(copy("drawer_reset_default"), role: .destructive) {
                withAnimation(.spring(duration: 0.28, bounce: 0.2)) {
                    store.reset()
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        } message: {
            Text(copy("drawer_reset_message"))
        }
    }

    // MARK: - Quick Section Header & 2-Column Bento Tiles

    private func quickHeader(pinned: Int) -> some View {
        HStack {
            Text(copy("me_section_quick"))
                .font(.montserratBold(13))
                .foregroundStyle(Theme.v3TextAccent)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if editing {
                Text("\(pinned) / \(DrawerCustomization.maxQuick)")
                    .font(.montserratMedium(12))
                    .monospacedDigit()
                    .foregroundStyle(Theme.v3Text2)
                    .padding(.trailing, 4)
            } else if showCustomizeEntry {
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(duration: 0.28, bounce: 0.2)) {
                        editing = true
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image("drawer-customize")
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 15, height: 15)
                        Text(copy("drawer_customize"))
                            .font(.montserratSemiBold(13))
                    }
                    .foregroundStyle(Theme.v3TextAccent)
                    .padding(.horizontal, 11)
                    .frame(height: 32)
                    .background(Theme.brand.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copy("drawer_customize_title"))
            }
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 40)
    }

    private func quickGrid(_ entries: [DrawerEntry]) -> some View {
        let cols = singleColumnQuick ? 1 : 2
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: cols),
            spacing: 8
        ) {
            ForEach(entries) { entry in
                quickTile(entry, allQuick: entries)
            }
        }
    }

    private func quickTile(_ entry: DrawerEntry, allQuick: [DrawerEntry]) -> some View {
        let name = entry.title(l10n: l10n, drawerCopy: copy)
        let unread = (!editing && entry == .notifications && unreadCount > 0) ? unreadCount : nil
        let showNewDot = !editing && unread == nil && entry.isNew
        let isDragging = draggedEntry == entry

        // Asymmetric V3 icon block: 10 / 10 / 10 / 4pt bottom-trailing cut
        let iconRadii = RectangleCornerRadii(topLeading: 10, bottomLeading: 10, bottomTrailing: 4, topTrailing: 10)

        let tileContent = HStack(spacing: 7) {
            ZStack(alignment: .topTrailing) {
                Image(entry.iconAssetName)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 17, height: 17)
                    .foregroundStyle(Theme.v3TextAccent)
                    .frame(width: 30, height: 30)
                    .background(UnevenRoundedRectangle(cornerRadii: iconRadii, style: .continuous).fill(Theme.brand.opacity(0.15)))

                if showNewDot {
                    Circle()
                        .fill(Theme.brand)
                        .overlay(Circle().strokeBorder(Theme.v3CardFill, lineWidth: 2))
                        .frame(width: 10, height: 10)
                        .offset(x: 2, y: -2)
                }
            }

            Text(name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.v3Text1)
                .lineLimit(singleColumnQuick ? nil : 2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let unread {
                Text(unread > 99 ? "99+" : "\(unread)")
                    .font(.montserratBold(10))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Color(hex: 0xE53935), in: Capsule())
            }

            if editing {
                Image("drawer-hide")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                    .foregroundStyle(Theme.v3TextAccent)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isDragging ? Theme.brand.opacity(0.45) : Theme.v3CardHairline, lineWidth: isDragging ? 1.2 : 0.75)
        )
        .scaleEffect(isDragging ? 1.04 : 1.0)
        .shadow(color: isDragging ? .black.opacity(0.16) : .clear, radius: 6, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

        return Group {
            if editing {
                tileContent
                    .onTapGesture {
                        draggedEntry = nil
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(duration: 0.25, bounce: 0.2)) {
                            store.update { $0.unpin(entry) }
                        }
                    }
                    .onDrag {
                        draggedEntry = entry
                        return NSItemProvider(object: entry.key as NSString)
                    }
                    .onDrop(of: [.text], delegate: DrawerReorderDropDelegate(
                        target: entry,
                        list: allQuick,
                        dragged: $draggedEntry,
                        onReorder: { reordered in
                            withAnimation(.spring(duration: 0.22)) {
                                store.update { $0.reorderQuick(reordered) }
                            }
                        }
                    ))
                    .accessibilityLabel(copy.format("drawer_cd_unpin", name))
                    .accessibilityAction(named: copy("secure_dns_move_up")) {
                        withAnimation(.spring(duration: 0.22)) { store.update { $0.moveBy(entry, delta: -1, gates: gates) } }
                    }
                    .accessibilityAction(named: copy("secure_dns_move_down")) {
                        withAnimation(.spring(duration: 0.22)) { store.update { $0.moveBy(entry, delta: +1, gates: gates) } }
                    }
            } else {
                tileContent
                    .onTapGesture {
                        onOpen?(entry)
                    }
                    .onLongPressGesture(minimumDuration: 0.4) {
                        if showCustomizeEntry {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            withAnimation(.spring(duration: 0.28, bounce: 0.2)) { editing = true }
                        }
                    }
                    .accessibilityIdentifier("drawer-tile-\(entry.key)")
            }
        }
    }

    // MARK: - Connected Segmented Section Rows

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.montserratBold(13))
            .foregroundStyle(Theme.v3TextAccent)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 8)
    }

    private func drawerRow(
        entry: DrawerEntry,
        index: Int,
        total: Int,
        hidden: Bool,
        sectionEntries: [DrawerEntry]
    ) -> some View {
        let name = entry.title(l10n: l10n, drawerCopy: copy)
        let unread = (!editing && !hidden && entry == .notifications && unreadCount > 0) ? unreadCount : nil
        let showNew = !editing && !hidden && unread == nil && entry.isNew
        let isDragging = draggedEntry == entry

        let topR: CGFloat = (isDragging || total <= 1 || index == 0) ? 20 : 5
        let botR: CGFloat = (isDragging || total <= 1 || index == total - 1) ? 20 : 5
        let radii = RectangleCornerRadii(topLeading: topR, bottomLeading: botR, bottomTrailing: botR, topTrailing: topR)

        let rowBody = HStack(spacing: 12) {
            if editing {
                Button {
                    draggedEntry = nil
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(duration: 0.26, bounce: 0.2)) {
                        if hidden {
                            store.update { $0.show(entry) }
                        } else {
                            store.update { $0.hide(entry) }
                        }
                    }
                } label: {
                    Image(hidden ? "drawer-show" : "drawer-hide")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 21, height: 21)
                        .foregroundStyle(hidden ? Theme.v3TextAccent : Theme.v3FloatingPillContent)
                        .frame(width: 32, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copy.format(hidden ? "drawer_cd_show" : "drawer_cd_hide", name))
                .transition(.scale(scale: 0.5).combined(with: .opacity))
            }

            if !editing || dynamicTypeSize < .accessibility1 {
                Image(entry.iconAssetName)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 21, height: 21)
                    .foregroundStyle(hidden ? Theme.v3Text2 : Theme.v3FloatingPillContent)
                    .accessibilityHidden(true)
            }

            Text(name)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(hidden ? Theme.v3Text2 : Theme.v3Text1)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let unread {
                Text(unread > 99 ? "99+" : "\(unread)")
                    .font(.montserratBold(10))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color(hex: 0xE53935), in: Capsule())
            } else if showNew {
                Text("NEW")
                    .font(.montserratBold(10))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Theme.brand, in: Capsule())
            }

            if editing && !hidden {
                HStack(spacing: 2) {
                    Button {
                        pinEntry(entry)
                    } label: {
                        Image(systemName: "pin")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.v3FloatingPillContent)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(copy.format("drawer_cd_pin", name))

                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.v3Text2)
                        .frame(width: 30, height: 36)
                        .accessibilityHidden(true)
                }
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .padding(.leading, editing ? 8 : 16)
        .padding(.trailing, (editing && !hidden) ? 8 : 16)
        .padding(.vertical, 10)
        .frame(minHeight: 52)
        .background(UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).fill(Theme.v3CardFill))
        .overlay(
            UnevenRoundedRectangle(cornerRadii: radii, style: .continuous)
                .strokeBorder(isDragging ? Theme.brand.opacity(0.45) : Theme.v3CardHairline, lineWidth: isDragging ? 1.2 : 0.5)
        )
        .scaleEffect(isDragging ? 1.03 : 1.0)
        .shadow(color: isDragging ? .black.opacity(0.14) : .clear, radius: 6, y: 2)
        .contentShape(Rectangle())

        return Group {
            if editing && !hidden {
                rowBody
                    .onDrag {
                        draggedEntry = entry
                        return NSItemProvider(object: entry.key as NSString)
                    }
                    .onDrop(of: [.text], delegate: DrawerReorderDropDelegate(
                        target: entry,
                        list: sectionEntries,
                        dragged: $draggedEntry,
                        onReorder: { reordered in
                            withAnimation(.spring(duration: 0.22)) {
                                store.update { $0.reorderSection(entry.section, visible: reordered) }
                            }
                        }
                    ))
                    .accessibilityAction(named: copy("secure_dns_move_up")) {
                        withAnimation(.spring(duration: 0.22)) { store.update { $0.moveBy(entry, delta: -1, gates: gates) } }
                    }
                    .accessibilityAction(named: copy("secure_dns_move_down")) {
                        withAnimation(.spring(duration: 0.22)) { store.update { $0.moveBy(entry, delta: +1, gates: gates) } }
                    }
            } else if editing && hidden {
                rowBody
                    .onTapGesture {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(duration: 0.26, bounce: 0.2)) {
                            store.update { $0.show(entry) }
                        }
                    }
            } else {
                rowBody
                    .onTapGesture {
                        onOpen?(entry)
                    }
                    .onLongPressGesture(minimumDuration: 0.4) {
                        if showCustomizeEntry {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            withAnimation(.spring(duration: 0.28, bounce: 0.2)) { editing = true }
                        }
                    }
                    .accessibilityIdentifier(entry.iconAssetName)
            }
        }
    }

    private func dashedHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Theme.v3Text2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 64)
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Theme.brand.opacity(0.30), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
    }

    private func pinEntry(_ entry: DrawerEntry) {
        draggedEntry = nil
        let currentQuick = store.customization.layout(gates: gates).quick
        if currentQuick.count >= DrawerCustomization.maxQuick {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showToast(copy.format("drawer_quick_full", String(DrawerCustomization.maxQuick)))
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.spring(duration: 0.26, bounce: 0.2)) {
            store.update { $0.pin(entry) }
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { toastMessage = text }
        Task {
            try? await Task.sleep(for: .seconds(2.0))
            if toastMessage == text {
                withAnimation(.easeInOut(duration: 0.2)) { toastMessage = nil }
            }
        }
    }
}

private struct DrawerReorderDropDelegate: DropDelegate {
    let target: DrawerEntry
    let list: [DrawerEntry]
    @Binding var dragged: DrawerEntry?
    let onReorder: ([DrawerEntry]) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragged, dragged != target,
              let fromIdx = list.firstIndex(of: dragged),
              let toIdx = list.firstIndex(of: target) else { return }
        var reordered = list
        let moved = reordered.remove(at: fromIdx)
        reordered.insert(moved, at: toIdx)
        UISelectionFeedbackGenerator().selectionChanged()
        onReorder(reordered)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragged = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard let dragged, list.contains(dragged) else {
            return DropProposal(operation: .cancel)
        }
        return DropProposal(operation: .move)
    }
}

// MARK: - Standalone Customize Drawer Page (Settings -> Appearance -> 自定义侧边栏)

struct DrawerCustomizeView: View {
    let user: PixivOAuthUser?
    var store: DrawerMenuStore = .shared

    @State private var editing = true
    @State private var discoveryReady = false
    @State private var referralEnabled = false

    @Environment(OnboardingStore.self) private var l10n

    private var copy: DrawerCopy { DrawerCopy(tag: l10n.activeTag) }

    var body: some View {
        let uid = user?.id ?? 0
        let gates = DrawerGates(
            loggedIn: uid > 0,
            isLite: false,
            isDebug: false,
            discoveryReady: discoveryReady,
            referralEnabled: referralEnabled,
            feedbackEnabled: uid > 0 && uid != 31_660_292
        )

        VStack(spacing: 0) {
            Text(copy("drawer_customize_hint"))
                .font(.system(size: 13))
                .foregroundStyle(Theme.v3Text2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 6)

            DrawerMenuListContent(
                user: user,
                gates: gates,
                unreadCount: 0,
                editing: $editing,
                store: store,
                showCustomizeEntry: false
            )
        }
        .background(Theme.v3Bg.ignoresSafeArea())
        .settingsToolbar(copy("drawer_customize_title"))
        .task(id: uid) {
            guard uid > 0 else { return }
            let profile = await LocalDiscoveryProfile.load(owner: uid)
            discoveryReady = profile.ready
            if let info = await BorrowedSearchRemoteConfig.shared.accountInfo(uid: uid) {
                referralEnabled = info.referralEnabled == true
            }
        }
    }
}
