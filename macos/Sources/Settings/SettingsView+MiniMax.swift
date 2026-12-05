import SwiftUI

/// API key and region configuration sheet for MiniMax Token Plan / Coding Plan.
struct MiniMaxKeySheet: View {
    let endpoint: String
    let tokenStored: Bool
    var onDone: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var tokenDraft = ""
    @State private var region = "global"
    @State private var initialRegion = "global"
    @State private var isBusy = false
    @State private var message: String?

    private var client: HeadroomClient { HeadroomClient(endpoint: endpoint) }

    private var cleanToken: String {
        tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var regionChanged: Bool {
        region != initialRegion
    }

    private var canSave: Bool {
        !isBusy && (!cleanToken.isEmpty || (tokenStored && regionChanged))
    }

    private var portalKeysURL: String {
        region == "cn"
            ? "https://platform.minimaxi.com/user-center/basic-information/interface-key"
            : "https://platform.minimax.io/user-center/basic-information/interface-key"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(HeadroomCopy.miniMax)
                    .font(.headline)
                Spacer()
                Text(tokenStored ? HeadroomCopy.inKeychain : "Not set")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            SecureField(
                "Token Plan API key",
                text: $tokenDraft,
                prompt: Text(tokenStored ? HeadroomCopy.settingsKeySavedPrompt : "sk-cp-…")
            )
            .textFieldStyle(.roundedBorder)
            .onSubmit {
                if canSave {
                    Task { await save() }
                }
            }

            Picker("Region", selection: $region) {
                Text("Global (minimax.io)").tag("global")
                Text("China (minimaxi.com)").tag("cn")
            }
            .pickerStyle(.segmented)

            Text("Needs a MiniMax Token Plan / Coding Plan key (sk-cp-…). Stored in Keychain, never in /usage. Also reads ~/.mmx/config.json or MINIMAX_API_KEY.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if tokenStored {
                    Button(HeadroomCopy.settingsDisconnect, role: .destructive) {
                        Task { await disconnect() }
                    }
                    .disabled(isBusy)
                }

                Button(HeadroomCopy.settingsCreateToken) {
                    if let url = URL(string: portalKeysURL) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)

                Spacer()

                Button("Cancel") { dismiss() }
                    .disabled(isBusy)

                Button(tokenStored && cleanToken.isEmpty
                       ? "Save"
                       : (tokenStored ? HeadroomCopy.settingsReplace : HeadroomCopy.settingsConnect)) {
                    Task { await save() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)

                if isBusy {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .padding(20)
        .frame(width: 420)
        .task {
            if let cfg = try? await client.fetchMiniMaxConfiguration(),
               let loaded = cfg.region,
               loaded == "global" || loaded == "cn" {
                region = loaded
                initialRegion = loaded
            }
        }
    }

    private func save() async {
        guard canSave else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            if !cleanToken.isEmpty {
                try TokenStore.minimax.save(cleanToken)
            }
            _ = try await client.saveMiniMaxConfiguration(region: region)
            _ = try? await client.setSources(
                ["minimax": true],
                dismissed: ["minimax": false]
            )
            try? await client.refresh(sources: ["minimax"])
            await client.waitForRefresh(sources: ["minimax"])
            await onDone()
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }

    private func disconnect() async {
        isBusy = true
        defer { isBusy = false }
        TokenStore.minimax.delete()
        try? await client.refresh(sources: ["minimax"])
        await client.waitForRefresh(sources: ["minimax"])
        await onDone()
        dismiss()
    }
}
