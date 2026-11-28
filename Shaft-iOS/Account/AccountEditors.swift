import ImageIO
import PhotosUI
import SwiftUI

struct AccountCredentialsView: View {
    let auth: AuthViewModel
    let uid: Int64

    @Environment(OnboardingStore.self) private var l10n
    @State private var state: PixivMeStateResponse.UserState?
    @State private var email = ""
    @State private var pixivID = ""
    @State private var password = ""
    @State private var newPassword = ""
    @State private var confirmation = ""
    @State private var task: Task<Void, Never>?
    @State private var busy = false
    @State private var message: LocalizedKey?
    @State private var failed = false

    private let api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)

    var body: some View {
        Form {
            if let state {
                Section {
                    if let address = auth.token?.user?.mailAddress, !address.isEmpty {
                        LabeledContent(l10n.t(.accountEmail), value: address)
                    }
                    TextField(l10n.t(.accountNewEmail), text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if state.can_change_pixiv_id {
                        TextField(l10n.t(.accountNewPixivID), text: $pixivID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                .disabled(busy)

                Section {
                    SecureField(l10n.t(.accountCurrentPassword), text: $password).textContentType(.password)
                    SecureField(l10n.t(.accountNewPassword), text: $newPassword).textContentType(.newPassword)
                    if !newPassword.isEmpty {
                        SecureField(l10n.t(.accountConfirmPassword), text: $confirmation).textContentType(.newPassword)
                    }
                }
                .disabled(busy)
                Button(l10n.t(.accountSave), action: save)
                    .disabled(busy || !canSave(state))
            } else if failed {
                Button(l10n.t(.accountRetry)) { task = Task { await load() } }
            } else {
                ProgressView()
            }
            if busy { ProgressView() }
            if let message { Text(l10n.t(message)).foregroundStyle(failed ? Color.red : Theme.v3Text2) }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.v3Bg)
        .settingsToolbar(l10n.t(.stEditAccount))
        .task { await load() }
        .onDisappear { task?.cancel() }
    }

    private func canSave(_ state: PixivMeStateResponse.UserState) -> Bool {
        let changedID = state.can_change_pixiv_id && !pixivID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return (!state.has_password || !password.isEmpty)
            && (email.isEmpty || validAccountEmail(email))
            && (newPassword.isEmpty || newPassword == confirmation)
            && (!email.isEmpty || !newPassword.isEmpty || changedID)
    }

    private func load() async {
        message = nil
        failed = false
        do { state = try await api.accountState(uid: uid) }
        catch where !Task.isCancelled { failed = true; message = .accountRequestFailed }
        catch {}
    }

    private func save() {
        guard let state, canSave(state), !busy else { return }
        var fields = ["current_password": password]
        if !email.isEmpty { fields["new_mail_address"] = email.trimmingCharacters(in: .whitespacesAndNewlines) }
        let newID = pixivID.trimmingCharacters(in: .whitespacesAndNewlines)
        if state.can_change_pixiv_id, !newID.isEmpty { fields["new_user_account"] = newID }
        if !newPassword.isEmpty { fields["new_password"] = newPassword }
        message = nil
        busy = true
        task = Task {
            defer { busy = false }
            do {
                try await api.editAccount(fields, uid: uid)
                if !Task.isCancelled {
                    email = ""; pixivID = ""; password = ""; newPassword = ""; confirmation = ""
                    await auth.refresh(expectedUID: uid)
                    failed = false
                    message = .accountSaved
                    self.state = (try? await api.accountState(uid: uid)) ?? state
                }
            } catch where !Task.isCancelled {
                failed = true
                message = .accountEditFailed
            } catch {}
        }
    }
}

struct PixivProfileEditor: View {
    enum Mode { case profile, workspace }
    private struct AvatarDraft {
        let item: PhotosPickerItem
        let jpeg: Data
    }
    let auth: AuthViewModel
    let uid: Int64
    let mode: Mode

    @Environment(OnboardingStore.self) private var l10n
    @State private var fields: [String: String] = [:]
    @State private var original: [String: String] = [:]
    @State private var presets: PixivProfilePresets.Presets?
    @State private var loaded = false
    @State private var busy = false
    @State private var failed = false
    @State private var message: LocalizedKey?
    @State private var photo: PhotosPickerItem?
    @State private var avatar: AvatarDraft?
    @State private var task: Task<Void, Never>?

    private let api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
    private let workspaceLabels: [(String, LocalizedKey)] = [
        ("pc", .workspacePC), ("monitor", .workspaceMonitor), ("tool", .workspaceTool),
        ("scanner", .workspaceScanner), ("tablet", .workspaceTablet), ("mouse", .workspaceMouse),
        ("printer", .workspacePrinter), ("desktop", .workspaceDesktop), ("music", .workspaceMusic),
        ("desk", .workspaceDesk), ("chair", .workspaceChair), ("comment", .workspaceComment)
    ]

    var body: some View {
        Form {
            if loaded {
                Group {
                    if mode == .profile { profileFields }
                    else {
                        ForEach(workspaceLabels, id: \.0) { key, label in
                            TextField(l10n.t(label), text: field(key), axis: key == "comment" ? .vertical : .horizontal)
                        }
                    }
                }
                .disabled(busy)
                Button(l10n.t(.accountSave), action: save)
                    .disabled(busy || avatarPending || (fields == original && selectedAvatar == nil)
                              || (mode == .profile && (fields["user_name"]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
                                                      || !Self.validBirthday(fields["birthday"] ?? ""))))
            } else if failed {
                Button(l10n.t(.accountRetry)) { task = Task { await load() } }
            } else {
                ProgressView()
            }
            if busy { ProgressView() }
            if let message { Text(l10n.t(message)).foregroundStyle(failed ? Color.red : Theme.v3Text2) }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.v3Bg)
        .settingsToolbar(l10n.t(mode == .profile ? .stEditProfile : .stWorkspace))
        .task { await load() }
        .task(id: photo) { await loadAvatar(photo) }
        .onDisappear { task?.cancel() }
    }

    private var selectedAvatar: Data? { avatar?.item == photo ? avatar?.jpeg : nil }
    private var avatarPending: Bool { photo != nil && selectedAvatar == nil }

    private var profileFields: some View {
        let avatarLabel = l10n.t(.accountAvatar)
        return Group {
            PhotosPicker(selection: $photo, matching: .images) {
                HStack {
                    if let imageData = selectedAvatar, let image = UIImage(data: imageData) {
                        Image(uiImage: image).resizable().scaledToFill().frame(width: 48, height: 48).clipShape(.circle)
                    } else {
                        MyAvatarView(userId: uid, size: 48)
                    }
                    Text(avatarLabel)
                }
            }
            TextField(l10n.t(.accountDisplayName), text: field("user_name"))
            TextField(l10n.t(.accountWebsite), text: field("webpage"))
                .keyboardType(.URL).textInputAutocapitalization(.never)
            TextField("X / Twitter", text: field("twitter")).textInputAutocapitalization(.never)
            TextField(l10n.t(.accountBio), text: field("comment"), axis: .vertical)
            Picker(l10n.t(.accountGender), selection: field("gender")) {
                Text(l10n.t(.accountUnspecified)).tag("unknown")
                Text(l10n.t(.accountMale)).tag("male")
                Text(l10n.t(.accountFemale)).tag("female")
            }
            TextField(l10n.t(.accountBirthday), text: field("birthday"))
                .keyboardType(.numbersAndPunctuation)
            if let presets {
                choices(.accountRegion, key: "address", options: presets.addresses)
                if presets.addresses.first(where: { $0.id.map(String.init) == fields["address"] })?.is_global == true {
                    choices(.accountCountry, key: "country", options: presets.countries)
                }
                choices(.accountOccupation, key: "job", options: presets.jobs)
            }
        }
    }

    private func choices(_ label: LocalizedKey, key: String, options: [PixivProfilePresets.Option]) -> some View {
        let values = options.compactMap { option in
            (option.code ?? option.id.map(String.init)).map { (value: $0, title: option.name) }
        }
        let current = fields[key] ?? ""
        return Picker(l10n.t(label), selection: field(key)) {
            if !values.contains(where: { $0.value == current }) {
                Text(current.isEmpty ? l10n.t(.accountUnspecified) : current).tag(current)
            }
            ForEach(values, id: \.value) { option in Text(option.title).tag(option.value) }
        }
    }

    private func field(_ key: String) -> Binding<String> {
        Binding(get: { fields[key] ?? "" }, set: { fields[key] = $0 })
    }

    private func load() async {
        failed = false
        message = nil
        do {
            let detail = try await api.currentUserDetail(uid: uid)
            if mode == .workspace {
                let workspace = detail.workspace
                fields = [
                    "pc": workspace?.pc ?? "", "monitor": workspace?.monitor ?? "", "tool": workspace?.tool ?? "",
                    "scanner": workspace?.scanner ?? "", "tablet": workspace?.tablet ?? "", "mouse": workspace?.mouse ?? "",
                    "printer": workspace?.printer ?? "", "desktop": workspace?.desktop ?? "", "music": workspace?.music ?? "",
                    "desk": workspace?.desk ?? "", "chair": workspace?.chair ?? "", "comment": workspace?.comment ?? ""
                ]
            } else {
                presets = try await api.profilePresets(uid: uid)
                let profile = detail.profile
                fields = [
                    "user_name": detail.user.name ?? "", "webpage": profile?.webpage ?? "",
                    "twitter": profile?.twitterAccount ?? "", "comment": detail.user.comment ?? "",
                    "gender": profile?.gender == "male" || profile?.gender == "female" ? profile?.gender ?? "unknown" : "unknown",
                    "birthday": profile?.birth ?? "", "address": profile?.addressID.map(String.init) ?? "",
                    "country": profile?.countryCode ?? "", "job": profile?.jobID.map(String.init) ?? ""
                ]
            }
            try Task.checkCancellation()
            original = fields
            loaded = true
        } catch where !Task.isCancelled { failed = true; message = .accountRequestFailed }
        catch {}
    }

    private func save() {
        guard !busy, !avatarPending else { return }
        let snapshot = fields
        let image = selectedAvatar
        busy = true
        message = nil
        task = Task {
            defer { busy = false }
            do {
                if mode == .workspace {
                    try await api.editWorkspace(snapshot, uid: uid)
                } else {
                    var body = snapshot
                    if presets?.addresses.first(where: { $0.id.map(String.init) == snapshot["address"] })?.is_global != true {
                        body.removeValue(forKey: "country")
                    }
                    try await api.editProfile(body, avatar: image, uid: uid)
                    await auth.refresh(expectedUID: uid)
                    await MyAvatarStore.shared.refresh(userId: uid)
                }
                try Task.checkCancellation()
                original = snapshot
                avatar = nil
                photo = nil
                failed = false
                message = .accountSaved
            } catch where !Task.isCancelled { failed = true; message = .accountRequestFailed }
            catch {}
        }
    }

    private func loadAvatar(_ selection: PhotosPickerItem?) async {
        guard let selection else { return }
        do {
            guard let bytes = try await selection.loadTransferable(type: Data.self),
                  let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1024
                  ] as CFDictionary),
                  let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.9),
                  jpeg.count < 5 * 1024 * 1024 else { throw PixivAPI.AccountEditFailure() }
            try Task.checkCancellation()
            guard photo == selection else { return }
            avatar = AvatarDraft(item: selection, jpeg: jpeg)
            failed = false
            message = nil
        } catch where !Task.isCancelled && photo == selection {
            avatar = nil
            photo = nil
            failed = true
            message = .accountInvalidPhoto
        }
        catch {}
    }

    private static func validBirthday(_ value: String) -> Bool {
        if value.isEmpty { return true }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: value) else { return false }
        return formatter.string(from: date) == value
    }
}

func validAccountEmail(_ value: String) -> Bool {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.utf8.count <= 254
        && trimmed.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
}
