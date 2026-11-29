import SwiftUI

enum FollowingExportField: CaseIterable, Identifiable, Sendable {
    case artistID, name, account
    var id: Self { self }

    var title: LocalizedKey {
        switch self {
        case .artistID: .followingExportID
        case .name: .followingExportName
        case .account: .followingExportAccount
        }
    }
}

struct FollowingExport: Sendable {
    private(set) var text = ""
    private(set) var count = 0

    mutating func append(fields: [FollowingExportField], id: Int64, name: String, account: String?) {
        let parts: [String] = fields.map { field in
            switch field {
            case .artistID: return String(id)
            case .name: return Self.oneLine(name)
            case .account:
                let value = Self.oneLine(account ?? "")
                let account = value.hasPrefix("@") ? String(value.dropFirst()) : value
                return account.isEmpty ? "" : "@\(account)"
            }
        }
        if count > 0 { text.append("\n") }
        text.append(parts.map { $0.isEmpty ? "—" : $0 }.joined(separator: " · "))
        count += 1
    }

    private static func oneLine(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

struct FollowingExportSheet: View {
    let filter: BookmarkFilter
    let isPartial: Bool
    let onCopy: (Int) -> Void

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss
    @State private var fields = FollowingExportField.allCases
    @State private var selected = Set(FollowingExportField.allCases)
    @State private var export: ExportRequest?
    @State private var feedback: LocalizedKey?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(fields) { field in
                        Button {
                            if selected.contains(field) { selected.remove(field) } else { selected.insert(field) }
                        } label: {
                            Label(l10n.t(field.title),
                                  systemImage: selected.contains(field) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected.contains(field) ? Theme.v3TextAccent : Theme.v3Text1)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected.contains(field) ? [.isSelected] : [])
                    }
                    .onMove { fields.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(l10n.t(.followingExportHint))
                        if isPartial { Text(l10n.t(.followingExportPartial)) }
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.v3Text2)
                    .textCase(nil)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .listRowBackground(Theme.v3CardFill)
                .disabled(export != nil)
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Theme.v3Bg)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    if let feedback {
                        Text(l10n.t(feedback))
                            .foregroundStyle(Theme.v3Text2)
                            .multilineTextAlignment(.center)
                    }
                    Button {
                        feedback = nil
                        export = ExportRequest(fields: fields.filter { selected.contains($0) })
                    } label: {
                        Text(l10n.t(export == nil ? .followingExportCopy : .followingExportPreparing))
                            .font(.montserratBold(15))
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Theme.v3TextAccent)
                    .disabled(selected.isEmpty || export != nil)
                    .accessibilityIdentifier("following-export-copy")
                }
                .padding(16)
                .background(Theme.v3Bg)
            }
            .navigationTitle(l10n.t(.followingExportTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.t(.actionCancel)) { dismiss() }
                }
            }
            .task(id: export?.id) {
                if let export { await copy(export) }
            }
        }
    }

    private func copy(_ request: ExportRequest) async {
        do {
            let output = try await BookmarkMirrorDatabase.shared.followingExport(filter: filter, fields: request.fields)
            try Task.checkCancellation()
            if output.count > 0 {
                UIPasteboard.general.string = output.text
                onCopy(output.count)
                dismiss()
            } else {
                feedback = .followingExportEmpty
            }
        } catch {
            if !Task.isCancelled { feedback = .followingExportFailed }
        }
        if !Task.isCancelled { export = nil }
    }

    private struct ExportRequest {
        let id = UUID()
        let fields: [FollowingExportField]
    }
}
