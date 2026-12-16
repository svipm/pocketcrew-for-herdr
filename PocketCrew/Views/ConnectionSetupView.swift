import SwiftUI
import UniformTypeIdentifiers

private enum SSHCredentialEntryMode: String, CaseIterable, Identifiable {
    case password = "Password"
    case privateKey = "Private key"

    var id: String { rawValue }
}

struct ConnectionSetupView: View {
    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var username = ""
    @State private var credentialMode: SSHCredentialEntryMode = .password
    @State private var password = ""
    @State private var privateKey = ""
    @State private var privateKeyFileName: String?
    @State private var isPickingKey = false
    @State private var profiles: [HostProfile] = []
    @State private var isSaving = false
    @State private var message: String?

    private let profileStore = HostProfileStore()
    private let credentialStore = KeychainCredentialStore()

    var body: some View {
        Form {
            Section {
                Label("Direct connection", systemImage: "lock.shield")
                    .font(.headline)
                    .foregroundStyle(PocketPalette.accent)
                Text("PocketCrew is designed to connect straight to your computer. No PocketCrew account or hosted relay is part of this setup.")
                    .font(.subheadline)
                    .foregroundStyle(PocketPalette.muted)
            }

            if !profiles.isEmpty {
                Section("Saved computers") {
                    ForEach(profiles) { profile in
                        VStack(alignment: .leading, spacing: 4) {
                            Label(profile.name, systemImage: "desktopcomputer")
                                .font(.subheadline.weight(.semibold))
                            Text("\(profile.username)@\(profile.hostname):\(profile.port)")
                                .font(.caption.monospaced())
                                .foregroundStyle(PocketPalette.muted)
                            Text("Saved on this device · not connected")
                                .font(.caption2)
                                .foregroundStyle(PocketPalette.amber)
                        }
                        .padding(.vertical, 3)
                    }
                    .onDelete(perform: deleteProfiles)
                }
            }

            Section("Computer details") {
                TextField("Name (for example, Mac mini)", text: $name)
                    .textContentType(.name)
                TextField("Host name, IP, or Tailscale address", text: $host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("SSH user name", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Port", text: $port)
                    .keyboardType(.numberPad)
            }

            Section("SSH authentication") {
                Picker("Method", selection: $credentialMode) {
                    ForEach(SSHCredentialEntryMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                switch credentialMode {
                case .password:
                    SecureField("SSH password", text: $password)
                        .textContentType(.password)
                case .privateKey:
                    VStack(alignment: .leading, spacing: 7) {
                        Button {
                            isPickingKey = true
                        } label: {
                            Label(privateKeyFileName ?? "Choose private key file", systemImage: "key.horizontal")
                        }
                        Text("Choose an unencrypted OpenSSH private key. Passphrase protected keys are not supported yet. The key is saved in Keychain.")
                            .font(.caption2)
                            .foregroundStyle(PocketPalette.muted)
                    }
                }
            }

            Section {
                Label("Configuration only", systemImage: "info.circle")
                    .font(.subheadline.weight(.semibold))
                Text("This saves the host details on this device and puts the credential in Keychain. SSH host verification and the Herdr connection are not active yet, so this does not test or connect to the computer.")
                    .font(.caption)
                    .foregroundStyle(PocketPalette.muted)
            }

            Section {
                Button(action: saveProfile) {
                    HStack {
                        Spacer()
                        if isSaving {
                            ProgressView()
                                .padding(.trailing, 6)
                        }
                        Text("Save computer")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(isSaving || !canSave)
            }
        }
        .navigationTitle("Add computer")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reloadProfiles() }
        .onChange(of: credentialMode) { _, mode in
            switch mode {
            case .password:
                privateKey = ""
                privateKeyFileName = nil
            case .privateKey:
                password = ""
            }
        }
        .fileImporter(isPresented: $isPickingKey, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            importPrivateKey(result)
        }
        .alert("Computer setup", isPresented: messageIsPresented) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private var canSave: Bool {
        guard !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let numericPort = UInt16(port), numericPort > 0 else { return false }
        switch credentialMode {
        case .password: return !password.isEmpty
        case .privateKey: return privateKey.contains("BEGIN OPENSSH PRIVATE KEY")
        }
    }

    private var messageIsPresented: Binding<Bool> {
        Binding(get: { message != nil }, set: { if !$0 { message = nil } })
    }

    private func saveProfile() {
        guard canSave, let numericPort = UInt16(port) else { return }
        isSaving = true
        Task {
            let credentialID = UUID()
            let credential: SSHCredential
            switch credentialMode {
            case .password: credential = .password(password)
            case .privateKey: credential = .privateKey(privateKey)
            }

            do {
                let profile = HostProfile(
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? host.trimmingCharacters(in: .whitespacesAndNewlines)
                        : name.trimmingCharacters(in: .whitespacesAndNewlines),
                    hostname: host.trimmingCharacters(in: .whitespacesAndNewlines),
                    port: numericPort,
                    username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                    credentialID: credentialID
                )
                try await credentialStore.save(credential, id: credentialID)
                do {
                    try await profileStore.save(profile)
                } catch {
                    try? await credentialStore.delete(id: credentialID)
                    throw error
                }
                await reloadProfiles()
                password = ""
                privateKey = ""
                privateKeyFileName = nil
                host = ""
                username = ""
                name = ""
                message = "Computer details saved on this device. Connection has not been tested."
            } catch {
                message = "Could not save computer details: \(error.localizedDescription)"
            }
            isSaving = false
        }
    }

    private func reloadProfiles() async {
        do {
            profiles = try await profileStore.profiles()
        } catch {
            message = "Could not load saved computers: \(error.localizedDescription)"
        }
    }

    private func importPrivateKey(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard data.count <= 64 * 1024,
                  let key = String(data: data, encoding: .utf8),
                  key.contains("BEGIN OPENSSH PRIVATE KEY") else {
                message = "Choose an unencrypted OpenSSH private key smaller than 64 KB."
                return
            }
            privateKey = key
            privateKeyFileName = url.lastPathComponent
        } catch {
            message = "Could not read private key: \(error.localizedDescription)"
        }
    }

    private func deleteProfiles(at offsets: IndexSet) {
        let removed = offsets.map { profiles[$0] }
        Task {
            do {
                for profile in removed {
                    try await credentialStore.delete(id: profile.credentialID)
                    try await profileStore.remove(id: profile.id)
                }
                await reloadProfiles()
            } catch {
                message = "Could not remove computer: \(error.localizedDescription)"
            }
        }
    }
}
