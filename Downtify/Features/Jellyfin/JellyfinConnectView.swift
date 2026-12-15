import SwiftUI

public struct JellyfinConnectView: View {
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var sessionStore = JellyfinSessionStore.shared

    @State private var serverUrl: String = ""
    @State private var username: String = ""
    @State private var password: String = ""

    @State private var isTesting = false
    @State private var isSigningIn = false
    @State private var quickConnectCode: String?
    @State private var quickConnectTask: Task<Void, Never>?
    @State private var serverInfo: JellyfinServerInfo?
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Image(systemName: "film.stack.fill")
                            .font(.system(size: 26))
                            .foregroundColor(DowntifyColor.primary)
                        Text("Connect to Jellyfin")
                            .font(DowntifyFont.sectionTitle)
                            .foregroundColor(DowntifyColor.textPrimary)
                    }

                    Text("Sign in to your Jellyfin server to browse media and download H.264 transcodes to the Files app.")
                        .font(DowntifyFont.caption)
                        .foregroundColor(DowntifyColor.textSecondary)
                }

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Server URL")
                            .font(DowntifyFont.caption)
                            .foregroundColor(DowntifyColor.textSecondary)

                        TextField("http://192.168.1.10:8096", text: $serverUrl)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .padding(12)
                            .background(DowntifyColor.surfaceRaised)
                            .cornerRadius(10)
                            .foregroundColor(DowntifyColor.textPrimary)
                    }

                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack {
                            if isTesting {
                                ProgressView()
                                    .tint(DowntifyColor.primary)
                            } else {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                            }
                            Text(isTesting ? "Testing..." : "Test Connection")
                                .font(DowntifyFont.bodyBold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(DowntifyColor.surfaceRaised)
                        .foregroundColor(DowntifyColor.primary)
                        .cornerRadius(10)
                    }
                    .disabled(isTesting || serverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let info = serverInfo {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(DowntifyColor.primary)
                            Text("\(info.serverName ?? "Jellyfin") • v\(info.version ?? "?")")
                                .font(DowntifyFont.caption)
                                .foregroundColor(DowntifyColor.textPrimary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(DowntifyColor.primary.opacity(0.14))
                        .cornerRadius(8)
                    }
                }

                Divider()
                    .background(DowntifyColor.surfaceRaised)

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Username")
                            .font(DowntifyFont.caption)
                            .foregroundColor(DowntifyColor.textSecondary)

                        TextField("Username", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(12)
                            .background(DowntifyColor.surfaceRaised)
                            .cornerRadius(10)
                            .foregroundColor(DowntifyColor.textPrimary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Password")
                            .font(DowntifyFont.caption)
                            .foregroundColor(DowntifyColor.textSecondary)

                        SecureField("Password", text: $password)
                            .padding(12)
                            .background(DowntifyColor.surfaceRaised)
                            .cornerRadius(10)
                            .foregroundColor(DowntifyColor.textPrimary)
                    }

                    Button {
                        Task { await signIn() }
                    } label: {
                        HStack {
                            if isSigningIn {
                                ProgressView()
                                    .tint(.black)
                            }
                            Text(isSigningIn ? "Signing In..." : "Sign In")
                                .font(DowntifyFont.bodyBold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(DowntifyColor.primary)
                        .foregroundColor(.black)
                        .cornerRadius(12)
                    }
                    .disabled(
                        isSigningIn
                        || serverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )

                    Button {
                        startQuickConnect()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "qrcode")
                            Text("Sign in with Quick Connect")
                                .font(DowntifyFont.bodyBold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(DowntifyColor.surfaceRaised)
                        .foregroundColor(DowntifyColor.primary)
                        .cornerRadius(12)
                    }
                    .disabled(isSigningIn || serverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let code = quickConnectCode {
                        VStack(spacing: 6) {
                            Text("Enter this code in Jellyfin → Quick Connect:")
                                .font(DowntifyFont.caption)
                                .foregroundColor(DowntifyColor.textSecondary)
                            Text(code)
                                .font(.system(size: 30, weight: .bold, design: .monospaced))
                                .foregroundColor(DowntifyColor.primary)
                                .tracking(4)
                            Button("Cancel Quick Connect", role: .destructive) {
                                quickConnectTask?.cancel()
                                quickConnectCode = nil
                            }
                            .font(DowntifyFont.caption)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .background(DowntifyColor.surfaceRaised)
                        .cornerRadius(12)
                    }
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(DowntifyFont.caption)
                        .foregroundColor(DowntifyColor.primary)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(DowntifyFont.caption)
                        .foregroundColor(.red)
                }
            }
            .padding(20)
        }
        .background(theme.currentBackground.ignoresSafeArea())
        .onAppear {
            if serverUrl.isEmpty, let existing = sessionStore.session?.serverUrl {
                serverUrl = existing
            }
        }
    }

    private func testConnection() async {
        isTesting = true
        errorMessage = nil
        statusMessage = nil
        do {
            let info = try await JellyfinAPI.shared.fetchPublicServerInfo(serverUrl: serverUrl)
            serverInfo = info
            statusMessage = "Connected to \(info.serverName ?? "Jellyfin")."
        } catch {
            serverInfo = nil
            errorMessage = error.localizedDescription
        }
        isTesting = false
    }

    private func signIn() async {
        isSigningIn = true
        errorMessage = nil
        statusMessage = nil
        do {
            _ = try await JellyfinAPI.shared.authenticateByName(
                serverUrl: serverUrl,
                username: username,
                password: password
            )
            password = ""
        } catch {
            errorMessage = error.localizedDescription
        }
        isSigningIn = false
    }

    private func startQuickConnect() {
        quickConnectTask?.cancel()
        errorMessage = nil
        statusMessage = nil

        quickConnectTask = Task {
            let enabled = await JellyfinAPI.shared.isQuickConnectEnabled(serverUrl: serverUrl)
            guard enabled else {
                errorMessage = "Quick Connect is not enabled on this Jellyfin server."
                return
            }
            do {
                let initRes = try await JellyfinAPI.shared.initiateQuickConnect(serverUrl: serverUrl)
                quickConnectCode = initRes.code
                for _ in 0..<60 {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    let poll = try await JellyfinAPI.shared.checkQuickConnect(serverUrl: serverUrl, secret: initRes.secret)
                    if poll.authenticated == true {
                        _ = try await JellyfinAPI.shared.authenticateWithQuickConnect(serverUrl: serverUrl, secret: initRes.secret)
                        quickConnectCode = nil
                        return
                    }
                }
                quickConnectCode = nil
                errorMessage = "Quick Connect timed out."
            } catch is CancellationError {
                quickConnectCode = nil
            } catch {
                quickConnectCode = nil
                errorMessage = error.localizedDescription
            }
        }
    }
}
