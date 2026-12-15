import AppKit
import SwiftUI

@MainActor struct SyncView: View {
    @ObservedObject var meter: Meter
    @ObservedObject var sync: LocalSync
    @State var entering = false
    var back: (() -> Void)? = nil
    var upgrade: (() -> Void)? = nil
    var close: () -> Void
    @State private var digits = ""
    @State private var removal: UUID?
    @State private var hermes = false
    @FocusState private var focused: Bool

    #if RENDER
    func showingHermes() -> Self {
        var copy = self
        copy._hermes = State(initialValue: true)
        return copy
    }
    #endif

    private func tag(_ id: UUID) -> String { "Mac " + id.uuidString.prefix(4) }

    @ViewBuilder private var pairing: some View {
        if let code = sync.code {
            VStack(spacing:8) {
                Text("Enter this code on your other Mac").font(.headline)
                Text(String(code.prefix(3)) + " " + code.suffix(3))
                    .font(.system(size:38,weight:.semibold,design:.rounded)).monospacedDigit()
                    .textSelection(.enabled).accessibilityLabel(code.map(String.init).joined(separator:" "))
                HStack {
                    Text("Expires in \(Text(sync.expires,style:.timer))")
                    Button("Cancel") { sync.cancel() }
                }.font(.callout)
            }.frame(maxWidth:.infinity)
        } else if entering && sync.state == nil {
            VStack(alignment:.leading,spacing:10) {
                Text("Enter the code from your other Mac").font(.headline)
                HStack {
                    TextField("000 000", text:$digits)
                        .textFieldStyle(.roundedBorder).font(.title2.monospacedDigit()).frame(width:142)
                        .focused($focused).accessibilityLabel("Six-digit pairing code")
                        .onChange(of:digits) { _, value in
                            digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
                        }.disabled(sync.joining)
                    Button(sync.joining ? "Finding…" : "Connect") {
                        sync.join(digits)
                    }
                        .disabled(digits.count != 6 || sync.joining).keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                    Button("Cancel") {
                        sync.cancel()
                        entering = false
                        digits = ""
                    }
                }
            }.onAppear { focused = true }
        } else if (sync.state?.secrets.count ?? 0) < 5 {
            HStack {
                Button(sync.state == nil ? "Show code" : "Show code for another Mac") {
                    sync.showCode()
                }.buttonStyle(.borderedProminent)
                if sync.state == nil {
                    Button("Enter code") { entering = true }
                }
            }.controlSize(.large)
        } else {
            Text("Five Macs linked. Remove a Mac to connect another.")
        }
    }

    @ViewBuilder private var connection: some View {
        if !meter.online {
            Text("Turn on the weekly check to match your ChatGPT account and workspace and read limits, resets and daily token totals.")
            Button("Enable weekly check") { meter.configure(nil,live:true) }.buttonStyle(.borderedProminent)
        } else if !sync.available {
            if meter.checking || meter.loading {
                HStack { ProgressView().controlSize(.small); Text("Checking this Mac…") }
            } else {
                Text("Sign in to ChatGPT in the latest Codex app on this Mac, then try again.")
                Button("Check again") { meter.reload() }
            }
        } else if sync.paused {
            Text("Sync paused. Switch back to the original ChatGPT account and workspace.")
        } else if let state = sync.active, !state.hosting {
            HStack {
                Text("Plan from " + tag(state.primary)).font(.headline)
                Spacer()
                Button(sync.busy ? "Syncing…" : "Sync now") { sync.syncNow() }.disabled(sync.busy)
            }
        } else {
            pairing
        }
    }

    @ViewBuilder private func devices(_ state: SyncState) -> some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("This Mac · " + String(sync.id.uuidString.prefix(4))).fontWeight(.semibold)
                Spacer()
                Text(state.hosting ? "Primary" : "Linked").foregroundStyle(.secondary)
            }
            ForEach(state.sources, id:\.device) { source in
                HStack {
                    VStack(alignment:.leading,spacing:2) {
                        Text(tag(source.device) + (source.device == state.primary ? " · Primary" : ""))
                        Text("Last update \(Text(source.captured,style:.relative)) ago")
                    }
                    Spacer()
                    if state.secrets[source.device] != nil {
                        Button(state.hosting ? "Remove" : "Disconnect") { removal = source.device }
                            .controlSize(.small)
                    }
                }.font(.callout)
            }
            if !sync.paused {
                Text("Keep Cost Lens open on the primary Mac. Updates resume automatically when the Macs reconnect.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var inclusion: Binding<Bool>? {
        guard let state = sync.active else { return nil }
        return Binding(get: { state.includeHermes }, set: { sync.includeHermes($0) })
    }

    var body: some View {
        VStack(alignment:.leading, spacing:15) {
            HStack {
                Label(sync.state == nil ? "Connect with a code" : "Paired Macs", systemImage: "number.square")
                    .foregroundStyle(accent).font(.headline)
                Spacer()
                if let back, sync.state == nil {
                    Button {
                        if sync.pending { sync.cancel() }
                        back()
                    } label: { Text("Back") }
                    .keyboardShortcut(.cancelAction)
                } else {
                    Button("Done", action: close).keyboardShortcut(.cancelAction)
                }
            }
            if sync.state == nil {
                Text("Use the same ChatGPT account and workspace on both Macs. Connect them to the same Wi-Fi or Ethernet network.")
                    .foregroundStyle(.secondary)
            }
            VStack(alignment:.leading, spacing:10) {
                connection
                if let notice = sync.notice { Text(notice).font(.callout) }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
                .background(accent.opacity(0.09), in:RoundedRectangle(cornerRadius:12))
            if let state = sync.state {
                devices(state)
                Toggle("Check weekly allowance and sync", isOn:Binding(
                    get:{meter.online}, set:{meter.configure(nil,live:$0)}))
            } else {
                Text("The Mac showing the code provides the billing plan. Paired Macs share token counts, models, effort levels and dates. Chats, credentials and invoices stay on this Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            HermesConnector(expanded: $hermes, inclusion: inclusion)
                .onChange(of: hermes) {
                    if hermes { ProductAnalytics.shared.track(.featureOpened, mode: meter.mode, feature: .hermes) }
                }
            if let upgrade, !sync.pending, !entering {
                Divider()
                Button(action: upgrade) {
                    HStack(spacing: 10) {
                        Image(systemName: "globe").foregroundStyle(accent).font(.title2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Switch to Google sync").fontWeight(.medium)
                            Text("Sync across networks without a primary Mac.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .fixedSize(horizontal:false,vertical:true)
        .padding(22).frame(width:430)
        .onChange(of:sync.state?.primary) { _,_ in entering = false; digits = "" }
        .alert("Disconnect this Mac?", isPresented:Binding(get:{ removal != nil },set:{ if !$0 {removal = nil} })) {
            Button("Disconnect",role:.destructive) { if let removal { sync.forget(removal) } }
            Button("Cancel",role:.cancel) {}
        } message:{
            Text("This removes its saved usage here. Other Macs can retain earlier copies. A new code is needed to reconnect.")
        }
    }
}

@MainActor struct HermesConnector: View {
    @Binding var expanded: Bool
    var inclusion: Binding<Bool>?
    @State private var pluginMessage: String?

    private func install() {
        let fm = FileManager.default
        let profile = fm.homeDirectoryForCurrentUser.appendingPathComponent(".hermes")
        let target = profile.appendingPathComponent("plugins/cost-lens")
        guard fm.fileExists(atPath: profile.path) else {
            pluginMessage = "Install Hermes on this Mac first."
            return
        }
        guard !fm.fileExists(atPath:target.path) else {
            pluginMessage = "The plug-in folder already exists. No files changed."
            return
        }
        do {
            guard let source = Bundle.main.resourceURL?.appendingPathComponent("cost-lens") else {
                throw CocoaError(.fileNoSuchFile)
            }
            try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
            try fm.copyItem(at:source, to:target)
            pluginMessage = "Copied to your default Hermes profile. Enable it in Terminal, then restart Hermes."
        } catch { pluginMessage = "Couldn’t copy the plug-in. Check the Hermes setup guide." }
    }

    var body: some View {
        DisclosureGroup("Hermes on this Mac", isExpanded:$expanded) {
            VStack(alignment:.leading,spacing:8) {
                Text("Optional. Records new direct ChatGPT plan requests in the default Hermes profile. Use only one subscription.")
                HStack {
                    Button("Copy plug-in to Hermes…", action:install)
                    Link("Setup guide ↗", destination: URL(string:"https://github.com/shimoverse/codex-cost-lens/tree/main/hermes")!)
                }
                if let pluginMessage { Text(pluginMessage) }
                Text("Run once in Terminal, then restart Hermes.")
                Text("hermes plugins enable cost-lens").font(.system(.callout,design:.monospaced)).textSelection(.enabled)
                if let inclusion {
                    Toggle("Include this Mac’s Hermes usage in sync", isOn: inclusion)
                    Text("Enable only if Hermes uses this ChatGPT account. Hermes can’t confirm the account automatically.")
                        .foregroundStyle(.secondary)
                }
            }.font(.callout).padding(.top,8)
        }
    }
}
