import AppKit
import SwiftUI

@MainActor struct SyncChoices: View {
    @ObservedObject var meter: Meter
    @ObservedObject var sync: LocalSync
    @ObservedObject var cloud: CloudSync
    var firstRun = false
    var showPlan: () -> Void
    var close: () -> Void

    private enum Page { case options, code, google }
    @State private var page = Page.options
    @State private var beforeGoogle = Page.options

    #if RENDER
    func showingGoogle() -> Self {
        var copy = self
        copy._page = State(initialValue: .google)
        return copy
    }

    func showingCode() -> Self {
        var copy = self
        copy._page = State(initialValue: .code)
        return copy
    }
    #endif

    private func google() {
        guard cloud.available, !cloud.committed, !sync.pending else { return }
        ProductAnalytics.shared.track(.modeSelected, mode: .google, entry: firstRun ? .onboarding : .upgrade)
        beforeGoogle = page
        page = .google
    }

    var body: some View {
        // The persisted commitment always wins over in-window navigation, even after sign-out.
        if cloud.committed || (cloud.available && page == .google) {
            GoogleSyncPane(meter: meter, sync: sync, cloud: cloud,
                           entry: cloud.committed ? .settings : firstRun ? .onboarding : .upgrade, back: { page = beforeGoogle },
                           showPlan: showPlan, close: close)
        } else if meter.iCloud.enabled {
            iCloudPane
        } else if sync.state != nil || page == .code || sync.pending {
            let upgrade: (() -> Void)? = cloud.available ? { google() } : nil
            SyncView(meter: meter, sync: sync, back: { page = .options },
                     upgrade: upgrade, close: close)
        } else {
            options
        }
    }

    private var iCloudPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            if firstRun { CostLensTitle() } else { BackButton(action: close) }
            Label("iCloud sync", systemImage: "icloud").font(.title.bold())
            Text("Your Macs connect automatically when they use the same Apple Account and ChatGPT workspace.")
                .fixedSize(horizontal: false, vertical: true)
            Text(meter.online ? meter.iCloud.status : "Sync is paused. Turn on weekly checks to resume.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("iCloud Drive shares your plan and Codex usage records. Prompts, replies, project names and chat titles stay on this Mac.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if firstRun && cloud.available { AnalyticsConsent() }
            HStack {
                if meter.online {
                    Button(meter.plan == nil ? "Set up plan" : "Edit plan", action: showPlan)
                        .disabled(!meter.canEditPlan)
                } else {
                    Button("Enable weekly checks") { meter.configure(nil, live: true) }
                }
                Spacer()
                if !firstRun && meter.online {
                    Button("Sync now") { meter.reload() }.disabled(meter.iCloud.busy)
                }
                Button("Done", action: close).buttonStyle(.borderedProminent)
            }
            Button("Turn off iCloud on this Mac") { meter.setICloud(false) }
                .buttonStyle(.plain).foregroundStyle(accent)
            Text("Stops sharing on this Mac and shows other sync options. Existing copies stay in iCloud.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(22).frame(width: panelWidth)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                if !firstRun { BackButton(action: close) }
                else { CostLensTitle() }
                Spacer()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(firstRun ? "One Mac or several?" : "Sync Macs").font(.title.bold())
                Text(firstRun ? "Track your ChatGPT plan’s weekly Codex allowance and estimate costs at OpenAI API rates."
                     : "Use the same ChatGPT account and workspace on each Mac.")
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 9) {
                if meter.iCloud.supported {
                    let ready = meter.iCloud.available
                    let canStart = meter.online || UserDefaults.standard.object(forKey: "online") == nil
                    choice("Sync with iCloud", !ready ? "Turn on iCloud Drive in System Settings." :
                           !canStart ? "Turn on weekly checks in plan settings." :
                           "Use the same Apple Account on each Mac.", icon: "icloud", featured: ready && canStart) {
                        meter.setICloud(true)
                    }.disabled(!ready || !canStart)
                }
                if cloud.available {
                    choice("Continue with Google", "Sync your Macs over the internet.",
                           icon: LensSymbol.cloudSync, featured: !meter.iCloud.available, action: google)
                }
                choice("Connect with a code", "Pair Macs on the same Wi-Fi or Ethernet network.",
                       icon: LensSymbol.pairingCode, featured: !cloud.available) {
                    ProductAnalytics.shared.track(.modeSelected, mode: .code, entry: firstRun ? .onboarding : .settings)
                    page = .code
                }
                choice("Use this Mac only", firstRun ? "Start now. You can add sync later."
                       : "Usage stays on this Mac.", icon: "desktopcomputer", current: !firstRun) {
                    meter.iCloud.stop()
                    ProductAnalytics.shared.track(.modeSelected, mode: .local, entry: firstRun ? .onboarding : .settings)
                    if firstRun { showPlan() } else { close() }
                }
            }
            if firstRun && cloud.available { AnalyticsConsent() }
        }.fixedSize(horizontal: false, vertical: true).padding(22).frame(width: panelWidth)
    }

    private func choice(_ title: String, _ detail: String, icon: String,
                        featured: Bool = false, current: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 21, weight: .medium))
                    .frame(width: 29).foregroundStyle(featured ? accent : Color.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: current ? "checkmark" : "chevron.right")
                    .font(.callout.bold()).foregroundStyle(current || featured ? accent : Color.secondary)
            }.padding(.horizontal, 14).padding(.vertical, 13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(featured ? accent.opacity(0.10) : Color.secondary.opacity(0.075),
                            in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityHint(detail)
            .accessibilityAddTraits(current ? [.isSelected] : [])
    }
}

@MainActor private struct GoogleSyncPane: View {
    @ObservedObject var meter: Meter
    @ObservedObject var sync: LocalSync
    @ObservedObject var cloud: CloudSync
    let entry: ProductAnalytics.Entry
    let back: () -> Void
    let showPlan: () -> Void
    let close: () -> Void

    @State private var hermes = false
    @State private var deleting = false
    @State private var restarting = false

    private var scope: String? {
        #if RENDER
        let now = meter.snapshot?.date ?? Date()
        #else
        let now = Date()
        #endif
        guard meter.online, let account = meter.account, account.fresh(now) else { return nil }
        return account.syncID
    }

    private var mismatched: Bool {
        if cloud.committed { return !cloud.deleted && !cloud.matched }
        guard let owner = sync.state?.owner, let scope else { return false }
        return owner != scope
    }

    private var connected: Bool { cloud.committed && cloud.signedIn && !cloud.deleted }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                if cloud.committed || !cloud.busy {
                    BackButton(action: cloud.committed ? close : back)
                }
                Spacer()
                Label("Google sync", systemImage: LensSymbol.cloudSync).font(.headline).foregroundStyle(accent)
            }
            if connected {
                account
            } else {
                if cloud.committed { reconnect } else { disclosure }
                if let message = cloud.notice { Text(message).font(.callout) }
                signIn
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(22).frame(width: panelWidth)
        .alert("Delete synced data?", isPresented: $deleting) {
            Button("Delete synced data", role: .destructive) { meter.deleteGoogle() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes the shared plan and usage for this ChatGPT workspace from Firebase. All Macs will stop syncing. Each Mac keeps its own local records.")
        }
        .alert("Start syncing again?", isPresented: $restarting) {
            Button("Start again") { meter.startGoogle(entry: entry, restart: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The previous cloud copy was deleted. This Mac will upload its local records. Other Macs need to reconnect separately.")
        }
    }

    private var disclosure: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Sync across networks").font(.title.bold())
            Text("Signing in starts sync. Use the same Google account and the same ChatGPT workspace on every Mac.")
            explanation("lock.shield", "What gets shared",
                "Firebase stores your plan and usage details, including request IDs, dates, models, effort, speed, token and tool counts. Chats, invoices and Codex credentials stay on your Mac.")
            explanation("arrow.right.circle", "A one-way switch",
                "After the first successful sync, this Mac can’t switch back to local or code mode. You can pause, sign out or delete synced data.")
            if let state = sync.state {
                Text(state.hosting
                     ? "This Mac is the primary. Your other Macs will stop syncing by code. Sign in to Google on each one to continue."
                     : "Only this Mac will leave the code group. Your other Macs can keep using codes.")
                    .font(.callout.weight(.medium)).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func explanation(_ image: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: image).font(.title3).foregroundStyle(accent)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var reconnect: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(cloud.deleted ? "Start a new sync" : "Reconnect this Mac").font(.title2.bold())
            Text(cloud.deleted ? "Your local records are still on this Mac. Sign in to start syncing again."
                 : "Sign in with your original Google account to resume syncing this ChatGPT workspace.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var checkAccount: some View {
        if !meter.online {
            Text("Enable weekly checks to verify your Codex account and workspace. ChatGPT Cost Lens also keeps daily token totals on this Mac.")
                .font(.callout)
            Button("Enable weekly checks") { meter.configure(nil, live: true) }.buttonStyle(.borderedProminent)
        } else if scope == nil || mismatched {
            if meter.checking || meter.loading {
                HStack { ProgressView().controlSize(.small); Text("Checking this Mac…") }
            } else {
                Text(mismatched ? "Switch back to the original ChatGPT account and workspace."
                     : "Sign in to Codex with ChatGPT on this Mac, then check again.")
                Button("Check again") { meter.reload() }
            }
        }
    }

    @ViewBuilder private var signIn: some View {
        if !cloud.available {
            Text("Google sync is unavailable in this build.").foregroundStyle(.secondary)
        } else if cloud.busy {
            HStack {
                ProgressView().controlSize(.small)
                Text(cloud.authorizing ? "Waiting for Google…" : "Syncing this Mac…")
                Spacer()
                if cloud.authorizing {
                    Button("Cancel") { meter.cancelGoogle() }.keyboardShortcut(.cancelAction)
                }
            }
        } else if scope == nil || mismatched {
            checkAccount
        } else {
            GoogleButton {
                if cloud.requiresRestart { restarting = true } else { meter.startGoogle(entry: entry) }
            }.frame(maxWidth: .infinity)
        }
    }

    private var account: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(cloud.paused || !cloud.matched ? "Sync paused" : cloud.busy ? "Syncing…" :
                            cloud.notice != nil ? "Check sync" : cloud.devices == 1 ? "This Mac is ready" : "Connected")
                        .font(.title2.bold())
                    Spacer()
                    if cloud.devices > 0 {
                        Text(cloud.devices == 1 ? "1 Mac" : "\(cloud.devices) Macs").foregroundStyle(.secondary)
                    }
                }
                if let email = cloud.email {
                    Text(email).lineLimit(1).truncationMode(.middle).help(email)
                }
                if let date = cloud.lastSynced {
                    Text("Last synced " + stamp(date) + " at " + time(date))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.padding(14).background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            if let message = cloud.notice { Text(message).font(.callout) }
            if cloud.devices == 1 && cloud.matched && !cloud.paused && !cloud.busy && cloud.notice == nil {
                Text("On your other Mac, choose Continue with Google and sign in with this account.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            checkAccount
            HStack {
                if !cloud.paused {
                    Button("Sync now") { meter.syncGoogle() }
                        .buttonStyle(.borderedProminent).disabled(!cloud.matched || !cloud.available)
                }
                Button(cloud.paused ? "Resume" : "Pause") { meter.pauseGoogle(!cloud.paused) }
                    .disabled(cloud.paused && !cloud.matched)
                Spacer()
                Button("Sign out") { meter.signOutGoogle() }
            }.disabled(cloud.busy)
            if meter.plan == nil && !cloud.paused && cloud.matched && cloud.lastSynced != nil {
                Divider()
                HStack {
                    Text("Compare costs with your subscription.").font(.callout)
                    Spacer()
                    Button("Set up plan", action: showPlan).disabled(cloud.busy)
                }
            }
            Divider()
            HermesConnector(expanded: $hermes, inclusion: Binding(
                get: { cloud.includeHermes }, set: { meter.setGoogleHermes($0) }))
                .onChange(of: hermes) {
                    if hermes { ProductAnalytics.shared.track(.featureOpened, mode: meter.mode, feature: .hermes) }
                }
                .disabled(cloud.busy || !cloud.matched || cloud.paused)
            Divider()
            Button("Delete synced data…", role: .destructive) { deleting = true }
                .disabled(cloud.busy || !cloud.matched || !cloud.available)
        }
    }
}

// Unmodified iOS @2x artwork from https://developers.google.com/identity/branding-guidelines
private struct GoogleButton: View {
    @Environment(\.colorScheme) private var scheme
    var action: () -> Void

    private var image: NSImage? {
        let name = scheme == .dark ? "SignInDark" : "SignInLight"
        #if RENDER
        return NSImage(contentsOfFile: "packaging/google/" + name + ".png")
        #else
        return Bundle.main.url(forResource: name, withExtension: "png").flatMap { NSImage(contentsOf: $0) }
        #endif
    }

    var body: some View {
        if let image {
            Button(action: action) {
                Image(nsImage: image).resizable().frame(width: 188, height: 44).contentShape(Capsule())
            }.buttonStyle(.plain).accessibilityLabel("Sign in with Google")
        } else {
            Button("Sign in with Google", action: action).controlSize(.large)
        }
    }
}
