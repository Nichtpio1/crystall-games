// Portions copyright 2026 Connor Gow: code taken from https://github.com/willfaust/Madeira (pull request #464)
// under GPL-3.0-or-later and modified for BCD in November 2026. See THIRD-PARTY-NOTICES.md.
// Portions copyright 2026 creeper4004: colour profiles and Settings > Appearance, from thebcd69/bcd-games pull request #27; GPL-3.0-only, modified for BCD in November 2026. See THIRD-PARTY-NOTICES.md.
import Foundation
import SwiftUI
import UIKit

@main
struct MadeiraApp: App {
    /// madeira-bcd: the screen orientation lock for a game's session (BCDOrientation.swift). The delegate answers which
    /// orientations a window may take: the three Info.plist declares until a session turns the lock on.
    @UIApplicationDelegateAdaptor(BCDOrientationDelegate.self) private var orientationDelegate

    init() {
        Self.setUp()
    }

    /// Crystall Games: what the app's start does, also run once when Crystall opens the games inside itself
    /// (CrystallGamesEntry below).
    @MainActor static func setUp() {
        // madeira-bcd: the Metal Performance HUD's performance insights (the
        // notes that stack up left of its panel: shader compiles, similar render
        // passes, blit encoders) cover the game. Off unless bcd.cfg says
        // env.MTL_HUD_INSIGHTS_ENABLED = 1, which is exported later and wins.
        setenv("MTL_HUD_INSIGHTS_ENABLED", "0", 0)
        // madeira-bcd (Porthole port, item 6): a Steam download to a slow external drive is written with fewer writers when bcd.cfg
        // says drive-gentle-writes = 1 (BCDDriveSpeed.swift). Without the line the answer is nil at once and nothing is measured.
        DepotDownloader.gentleChunks = { folder in
            guard MadeiraConfig.get(BCDDriveGentle.key) == "1" else { return nil }
            let decision = await Task.detached(priority: .utility) { BCDDriveGentle.decision(for: folder, keyOn: true) }.value
            if let line = decision.log { SteamLog.event(line) }
            return decision.limit
        }
        // ml1172: read the screen on the main thread; library entries, whose
        // default Resolution comes from it, are also made on other threads.
        _ = ResolutionChoices.screen
        // madeira-bcd: update packs are gone (owner's decision 2026-10-09, as
        // upstream); a pack an earlier build installed is deleted.
        if let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let packs = base.appendingPathComponent("MadeiraPacks", isDirectory: true)
            if FileManager.default.fileExists(atPath: packs.path) { try? FileManager.default.removeItem(at: packs) }
        }
        UserDefaults.standard.removeObject(forKey: "madeira.packs.enabled")
        // madeira-bcd (from Madeira #498): games and downloads keep going when BCD leaves the screen, if Settings >
        // Memory & performance > In the background says so (BackgroundRun.swift). Off: it only halts the audio
        // endpoint when BCD enters the background, which the "audio" background mode would otherwise keep alive.
        BackgroundRun.shared.start()
        LibraryController.duoNavigation = BCDDuoFeatures.active   // the native Duo interface's direction repeat; false everywhere else
        BCDTVOutputLive.install()   // TV mode (BCDTVOutputLive.swift): a game alone on an external display; nothing runs without one
    }

    /// Crystall Games: what the window's first appearance starts (also for CrystallGamesEntry).
    @MainActor static func appeared() {
        BCDLiveLogAccess.shared.restore()
        ExternalDrives.shared.mountAll()
        GamepadInput.shared.start()
        BCDControllerHub.shared.start(.live)
        HardwareInput.shared.start()
        JITNetworkShortcut.shared.restoreLeftover()
    }

    var body: some Scene {
        WindowGroup {
            // BCD's interface (BCDLiveFrontEnd, shown by ContentView) is the app's only interface.
            ContentView()
                .modifier(BCDSystemColorSchemeWatcher())
                .background(BCDTVAccessoryBridge())
                .modifier(BCDThemeTint())   // BCD Violet (the default) leaves the app's tint as it was; another profile tints the app
                .modifier(ClaimGamepadEvents())
                .onAppear {
                    // External drives (ExternalDrives.swift, from Madeira #464) are linked before Wine starts; controllers,
                    // their tester and the key mapping (BCDControllerHub.swift); the JIT network path monitor.
                    Self.appeared()
                }
                // madeira://jit-network/... (the Madeira JIT shortcut returning, JITNetwork.swift),
                // else madeira://play?exe=... (Home Screen shortcuts, SavesAndShortcuts.swift).
                .onOpenURL { url in if !JITNetworkShortcut.shared.handle(url) { ShortcutRouter.shared.handle(url) } }
        }
    }
}


/// Crystall Games (2026-12-13): Crystall loads this app's code into its own process and shows the games' screens
/// inside itself. Crystall finds this class through the Objective-C runtime (no exported symbol needed) and calls
/// +makeViewController: once per opening; the app's start-up runs the first time.
@objc(CrystallGamesEntry) public final class CrystallGamesEntry: NSObject {
    @MainActor private static var started = false

    /// Crystall Games (2026-12-14): the screen brings its own way back to Crystall, so Crystall leaves its button out.
    @objc public static var hasOwnBackButton: Bool { true }

    @MainActor @objc public static func makeViewController(_ game: String?) -> UIViewController {
        if !started {
            started = true
            MadeiraApp.setUp()
            MadeiraApp.appeared()
        }
        // Crystall's own screen for the game it opened (CrystallGameScreen) instead of BCD's interface
        CrystallGameContext.shared.appID = CrystallGameContext.appID(forCrystallGame: game)
        let root = ContentView()
            .modifier(BCDSystemColorSchemeWatcher())
            .background(BCDTVAccessoryBridge())
            .modifier(BCDThemeTint())
            .modifier(ClaimGamepadEvents())
            .onOpenURL { url in if !JITNetworkShortcut.shared.handle(url) { ShortcutRouter.shared.handle(url) } }
        let host = UIHostingController(rootView: AnyView(root))
        host.modalPresentationStyle = .fullScreen
        CrystallGameContext.shared.close = { [weak host] in
            // Crystall presents a container that holds this screen: close that
            let shown = host?.parent ?? host
            shown?.presentingViewController?.dismiss(animated: true)
        }
        return host
    }
}


// MARK: - Crystall Games: Crystall's own screen for a game

/// Crystall Games (2026-12-14): when Crystall opens a game, BCD's interface is replaced by this one screen for that game (Steam
/// sign-in, download, Play, its touch layout). Everything under it stays BCD's: the store and its actions (BCDLiveStore), the
/// questions and errors BCDLiveFrontEnd presents, and the game's session.
@MainActor final class CrystallGameContext: ObservableObject {
    static let shared = CrystallGameContext()
    /// The Steam app Crystall opened; nil: BCD's own interface (the app on its own).
    @Published var appID: Int?
    /// Back to Crystall: closes the screen Crystall presented.
    var close: (() -> Void)?

    /// Crystall's game ids (CrystallGames.m) and their Steam apps.
    static func appID(forCrystallGame id: String?) -> Int? {
        switch id {
        case "minecraft-legends": return CrystallGameLayouts.legends
        case "minecraft-dungeons": return CrystallGameLayouts.dungeons
        case "minecraft-dungeons-2": return CrystallGameLayouts.dungeons2
        default: return id.flatMap { Int($0) }
        }
    }
}

private enum CrystallLook {
    static let accent = Color(red: 0x8b / 255.0, green: 0x46 / 255.0, blue: 0xc8 / 255.0)
    static let card = Color.white.opacity(0.08)
    static func bytes(_ n: Int64?) -> String {
        guard let n, n > 0 else { return "–" }
        return ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
}

private struct CrystallCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CrystallLook.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.08)))
    }
}

private struct CrystallBigButton: View {
    let title: String
    let symbol: String
    var tint: Color = CrystallLook.accent
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.title3.weight(.bold))
                .frame(maxWidth: .infinity, minHeight: 54)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 16))
        .tint(tint)
    }
}

struct CrystallGameScreen: View {
    let appID: Int
    @ObservedObject var store: BCDStore
    @ObservedObject private var signIn = SteamSignInModel.shared
    @ObservedObject private var steam = SteamOwnedLibrary.shared
    @ObservedObject private var library = LibraryModel.shared
    @State private var confirmDelete = false
    @State private var layoutReset = false

    private var gameID: String { BCDLiveID.steam(appID) }
    private var game: BCDGame? { store.games.first { $0.id == gameID } }
    private var download: BCDDownload? { store.downloads.first { $0.id == gameID } }
    private var title: String { game?.title ?? CrystallGameLayouts.name(appID) ?? "Game" }
    private var steamArt: String { "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appID)/" }
    private var heroURL: URL? { game?.heroArt.first ?? URL(string: steamArt + "library_hero.jpg") }
    private var logoURL: URL? { game?.logoArt.first ?? URL(string: steamArt + "logo.png") }
    private var entry: LibraryEntry? { library.entries.first { $0.steamAppID == appID } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            AsyncImage(url: heroURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                LinearGradient(colors: [CrystallLook.accent.opacity(0.5), .black], startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea()
            .overlay(LinearGradient(colors: [.black.opacity(0.25), .black.opacity(0.75), .black.opacity(0.95)],
                                    startPoint: .top, endPoint: .bottom).ignoresSafeArea())

            ScrollView {
                VStack(spacing: 16) {
                    header
                    statusCard
                    if game?.state.isInstalled == true { controlsCard }
                    if game?.state.isInstalled == true { moreCard }
                }
                .frame(maxWidth: 620)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .top) { topBar }
        .preferredColorScheme(.dark)
        .tint(CrystallLook.accent)
        .confirmationDialog("Delete \(title) from this device?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let game { store.actions?.uninstall(game) } }
        } message: {
            Text("The game's files are removed. Your Steam account keeps the game, so you can download it again.")
        }
    }

    // MARK: Parts

    private var topBar: some View {
        HStack {
            Button { CrystallGameContext.shared.close?() } label: {
                Label("Crystall", systemImage: "chevron.backward")
                    .font(.headline)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(CrystallLook.accent.opacity(0.85), in: Capsule())
            }
            .foregroundStyle(.white)
            Spacer()
            if let name = signIn.accountName {
                Menu {
                    Text("Steam: \(name)")
                    Button("Sign out of Steam", role: .destructive) { signIn.signOut() }
                } label: {
                    Label(name, systemImage: "person.crop.circle")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private var header: some View {
        VStack(spacing: 10) {
            AsyncImage(url: logoURL) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Text(title).font(.largeTitle.weight(.heavy)).foregroundStyle(.white)
            }
            .frame(maxWidth: 380, maxHeight: 150)
            .shadow(color: .black.opacity(0.6), radius: 12)
        }
        .padding(.top, 24)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var statusCard: some View {
        CrystallCard {
            if !signIn.signedIn {
                CrystallSteamSignIn(gameTitle: title)
            } else if let download {
                downloading(download)
            } else if let game {
                switch game.state {
                case .ready:
                    CrystallBigButton(title: "Play", symbol: "play.fill") { store.actions?.play(game) }
                    Text("Ready to play · \(CrystallLook.bytes(game.size)) on this device")
                        .font(.footnote).foregroundStyle(.secondary)
                case .updateAvailable(let bytes):
                    CrystallBigButton(title: "Play", symbol: "play.fill") { store.actions?.play(game) }
                    Button { store.actions?.update(game) } label: {
                        Label("Update (\(CrystallLook.bytes(bytes)))", systemImage: "arrow.down.circle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                case .notInstalled:
                    Text("Download \(title)").font(.title3.weight(.bold))
                    Text("Size: \(CrystallLook.bytes(game.size)) · Free on this device: \(CrystallLook.bytes(store.system.freeDeviceBytes))")
                        .font(.subheadline).foregroundStyle(.secondary)
                    CrystallBigButton(title: "Download", symbol: "arrow.down.circle.fill") {
                        store.actions?.install(game, place: .device)
                    }
                case .queued:
                    ProgressView("Waiting to download…").frame(maxWidth: .infinity)
                case .downloading(let p), .installing(let p):
                    ProgressView(value: p) { Text("Downloading…") }
                case .broken(let reason):
                    Label("Something is wrong with the game's files", systemImage: "exclamationmark.triangle.fill")
                        .font(.headline).foregroundStyle(.yellow)
                    Text(reason).font(.subheadline).foregroundStyle(.secondary)
                    CrystallBigButton(title: "Check and repair files", symbol: "checkmark.shield") { store.actions?.verify(game) }
                }
            } else if steam.refreshing {
                ProgressView("Reading your Steam library…").frame(maxWidth: .infinity)
            } else {
                Label("\(title) is not in your Steam library", systemImage: "cart")
                    .font(.headline)
                Text("Crystall can only download games your Steam account owns. Copies from the Minecraft Launcher, the Microsoft Store or Game Pass don't count.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let url = URL(string: "https://store.steampowered.com/app/\(appID)/") {
                    Link(destination: url) {
                        Label("Get it on Steam", systemImage: "arrow.up.right.square").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("I bought it: check again") { store.actions?.refreshLibrary() }
                    .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder private func downloading(_ d: BCDDownload) -> some View {
        Text(d.paused ? "Download paused" : "Downloading \(title)").font(.title3.weight(.bold))
        ProgressView(value: d.fraction).tint(CrystallLook.accent)
        HStack {
            Text("\(CrystallLook.bytes(d.doneBytes)) of \(CrystallLook.bytes(d.totalBytes))")
            Spacer()
            if !d.paused, d.bytesPerSecond > 0 {
                Text("\(CrystallLook.bytes(Int64(d.bytesPerSecond)))/s")
            }
        }
        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        if let failed = d.failed {
            Text(failed).font(.footnote).foregroundStyle(.red)
        }
        HStack(spacing: 12) {
            Button {
                if d.paused { store.actions?.resumeDownload(d.id) } else { store.actions?.pauseDownload(d.id) }
            } label: {
                Label(d.paused ? "Continue" : "Pause", systemImage: d.paused ? "play.fill" : "pause.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            Button(role: .destructive) { store.actions?.cancelDownload(d.id) } label: {
                Label("Cancel", systemImage: "xmark").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        Text("Keep Crystall open while it downloads.").font(.footnote).foregroundStyle(.secondary)
    }

    private var controlsCard: some View {
        CrystallCard {
            Label("Touch controls", systemImage: "gamecontroller.fill").font(.headline)
            Text(CrystallGameLayouts.summary(appID) ?? "")
                .font(.subheadline).foregroundStyle(.secondary)
            Text("They show when the game starts without a controller. Change them in the game's menu (Edit controls); your changes stay with this game.")
                .font(.footnote).foregroundStyle(.secondary)
            if entry?.controls != nil {
                Button(layoutReset ? "Done: the next start uses \(title)'s layout" : "Back to \(title)'s layout") {
                    guard var e = entry else { return }
                    e.controls = nil
                    e.controlLayout = nil
                    library.save(e)
                    layoutReset = true
                }
                .disabled(layoutReset)
            }
        }
    }

    private var moreCard: some View {
        CrystallCard {
            Label("More", systemImage: "ellipsis.circle").font(.headline)
            if let game {
                Button { store.actions?.verify(game) } label: { Label("Check and repair files", systemImage: "checkmark.shield") }
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete from this device", systemImage: "trash") }
            }
        }
    }
}

/// Steam sign-in on Crystall's game screen (SteamSignInModel: a QR code for the Steam app, or the password and Steam Guard).
private struct CrystallSteamSignIn: View {
    let gameTitle: String
    enum Method: Hashable { case qr, password }
    @ObservedObject private var model = SteamSignInModel.shared
    @State private var method: Method = .qr
    @State private var account = ""
    @State private var password = ""
    @State private var code = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sign in to Steam").font(.title3.weight(.bold))
            Text("\(gameTitle) downloads from your Steam account. Crystall keeps the sign-in in this device's keychain.")
                .font(.subheadline).foregroundStyle(.secondary)
            if let prompt = model.guardPrompt {
                guardStep(prompt)
            } else {
                Picker("", selection: $method) {
                    Text("Steam app").tag(Method.qr)
                    Text("Password").tag(Method.password)
                }
                .pickerStyle(.segmented)
                if method == .qr { qrStep } else { passwordStep }
            }
            if let error = model.signInError {
                Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
            }
        }
        .onAppear { if method == .qr { model.beginQR() } }
        .onChange(of: method) { _, now in
            if now == .qr { model.beginQR() } else { model.cancelSignIn() }
        }
    }

    @ViewBuilder private var qrStep: some View {
        HStack(alignment: .center, spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(.white)
                if let image = model.qrImage {
                    Image(uiImage: image).interpolation(.none).resizable().scaledToFit().padding(10)
                } else {
                    ProgressView().tint(.black)
                }
            }
            .frame(width: 170, height: 170)
            VStack(alignment: .leading, spacing: 10) {
                Text("On your phone: open the Steam app, tap the shield (Steam Guard) and scan this code.")
                    .font(.subheadline)
                if let link = model.qrLink {
                    Link(destination: link) { Label("Steam app on this device", systemImage: "arrow.up.forward.app") }
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    @ViewBuilder private var passwordStep: some View {
        TextField("Steam account name", text: $account)
            .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(12).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        SecureField("Password", text: $password)
            .textContentType(.password)
            .padding(12).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        CrystallBigButton(title: model.signInBusy ? "Signing in…" : "Sign in", symbol: "person.badge.key.fill") {
            model.signIn(account: account, password: password)
        }
        .disabled(model.signInBusy || account.isEmpty || password.isEmpty)
    }

    @ViewBuilder private func guardStep(_ prompt: SteamGuardPrompt) -> some View {
        Label("Steam Guard", systemImage: "checkmark.shield.fill").font(.headline)
        if prompt.canApprove {
            Text("Approve the sign-in in the Steam app on your phone, or type the code.").font(.subheadline)
        }
        if prompt.codeType != nil {
            TextField(prompt.hint.isEmpty ? "Steam Guard code" : "Code (\(prompt.hint))", text: $code)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                .font(.title3.monospaced())
                .padding(12).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            CrystallBigButton(title: "Continue", symbol: "arrow.right") { model.submitGuardCode(code) }
                .disabled(code.isEmpty || model.signInBusy)
        }
        Button("Cancel", role: .cancel) { model.cancelSignIn() }
    }
}
