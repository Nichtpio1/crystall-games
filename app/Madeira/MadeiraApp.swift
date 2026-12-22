// Portions copyright 2026 Connor Gow: code taken from https://github.com/willfaust/Madeira (pull request #464)
// under GPL-3.0-or-later and modified for BCD in November 2026. See THIRD-PARTY-NOTICES.md.
// Portions copyright 2026 creeper4004: colour profiles and Settings > Appearance, from thebcd69/bcd-games pull request #27; GPL-3.0-only, modified for BCD in November 2026. See THIRD-PARTY-NOTICES.md.
import Foundation
import SwiftUI
import UIKit
import GameController
import CryptoKit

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
        CrystallGameContext.insideCrystall = true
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

    /// The app's name in messages: Crystall when Crystall opened the games, else BCD. Read off the main thread too (an
    /// unchecked read of a value set once, before any game starts).
    nonisolated(unsafe) static var insideCrystall = false
    nonisolated static var appName: String { insideCrystall ? "Crystall" : "BCD" }

    /// Steam's art for the game Crystall opened (the Microsoft copy of Dungeons has none of its own).
    nonisolated static func steamArt(_ appID: Int, _ file: String) -> URL? {
        URL(string: "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appID)/\(file)")
    }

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
    @State private var confirmDelete = false
    @State private var copy: CrystallCopy = .steam
    @State private var confirmMicrosoftDelete = false
    @ObservedObject private var mojang = CrystallMojangDungeons.shared

    @ObservedObject private var dock = MadeiraDockModel.shared

    /// Steam games start through Valve's own client files. BCD downloads them in its settings, which Crystall's screen
    /// does not have: they are offered right here, before Play.
    private var needsSteamFiles: Bool { !dock.clientInstalled || dock.clientUnsupportedBuild != nil || dock.preparing }
    private var gameID: String { BCDLiveID.steam(appID) }
    private var hasMicrosoftCopy: Bool { appID == CrystallGameLayouts.dungeons }
    private var usesMicrosoft: Bool { hasMicrosoftCopy && copy == .microsoft }
    private var microsoftGame: BCDGame? {
        CrystallMojangFiles.entryID.flatMap { id in store.games.first { $0.id == BCDLiveID.local(id) } }
    }
    /// The copy the settings, controls and More belong to.
    private var activeGame: BCDGame? { usesMicrosoft ? microsoftGame : game }
    private var game: BCDGame? { store.games.first { $0.id == gameID } }
    private var download: BCDDownload? { store.downloads.first { $0.id == gameID } }
    private var title: String { game?.title ?? CrystallGameLayouts.name(appID) ?? "Game" }
    private var steamArt: String { "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appID)/" }
    private var heroURL: URL? { game?.heroArt.first ?? URL(string: steamArt + "library_hero.jpg") }
    private var logoURL: URL? { game?.logoArt.first ?? URL(string: steamArt + "logo.png") }
    var body: some View {
        ZStack {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    if hasMicrosoftCopy { copyPicker }
                    if usesMicrosoft {
                        CrystallCard { CrystallMicrosoftDungeons(store: store) }
                    } else {
                        statusCard
                    }
                    if CrystallSwitchCopy.titleID(appID) != nil { CrystallSwitchCard(appID: appID, title: title) }
                    if let installed = activeGame, installed.state.isInstalled {
                        CrystallGameSettingsCard(game: installed)
                        CrystallControlsCard(appID: appID, title: title)
                    }
                    if signIn.signedIn || usesMicrosoft { CrystallDeviceCard(store: store) }
                    if usesMicrosoft {
                        if mojang.phase == .ready { microsoftMoreCard }
                    } else if game?.state.isInstalled == true {
                        moreCard
                    }
                }
                .frame(maxWidth: 620)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Behind the screen: a wide picture filling it must not make the screen wider (which pushed the top bar's
        // buttons off its edges on Legends and Dungeons)
        .background { heroBackground }
        .safeAreaInset(edge: .top) { topBar }
        .preferredColorScheme(.dark)
        .tint(CrystallLook.accent)
        .onAppear {
            dock.refresh()
            guard hasMicrosoftCopy else { return }
            if let chosen = CrystallCopy.chosen(appID) {
                copy = chosen
            } else if CrystallMojangDungeons.entry != nil, game?.state.isInstalled != true {
                copy = .microsoft
                CrystallCopy.choose(.microsoft, for: appID)
            }
        }
        .onChange(of: copy) { _, now in if hasMicrosoftCopy { CrystallCopy.choose(now, for: appID) } }
        .confirmationDialog("Delete the Microsoft copy of \(title)?", isPresented: $confirmMicrosoftDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { mojang.delete() }
        } message: {
            Text("Its files are removed from this iPad. You can download them again from Mojang.")
        }
        .confirmationDialog("Delete \(title) from this device?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let game { store.actions?.uninstall(game) } }
        } message: {
            Text("The game's files are removed. Your Steam account keeps the game, so you can download it again.")
        }
    }

    // MARK: Parts

    private var heroBackground: some View {
        Color.black
            .overlay {
                AsyncImage(url: heroURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    LinearGradient(colors: [CrystallLook.accent.opacity(0.5), .black], startPoint: .top, endPoint: .bottom)
                }
            }
            .clipped()
            .overlay(LinearGradient(colors: [.black.opacity(0.25), .black.opacity(0.75), .black.opacity(0.95)],
                                    startPoint: .top, endPoint: .bottom))
            .ignoresSafeArea()
    }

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
                case .ready where needsSteamFiles, .updateAvailable where needsSteamFiles:
                    CrystallSteamFiles()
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
                Text(hasMicrosoftCopy
                     ? "Crystall can only download games your Steam account owns. Bought it in the Minecraft Launcher? Choose Microsoft account above."
                     : "Crystall can only download games your Steam account owns. Copies from the Minecraft Launcher, the Microsoft Store or Game Pass don't count.")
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

    /// Minecraft Dungeons: Steam's copy, or the Minecraft Launcher's from Mojang for a Microsoft account.
    private var copyPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Your copy", selection: $copy) {
                Text("Steam").tag(CrystallCopy.steam)
                Text("Microsoft account").tag(CrystallCopy.microsoft)
            }
            .pickerStyle(.segmented)
            Text(copy == .steam ? "Your copy from Steam." : "Your copy from the Minecraft Launcher, with your Microsoft account.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var microsoftMoreCard: some View {
        CrystallCard {
            Label("More", systemImage: "ellipsis.circle").font(.headline)
            Button { mojang.start(repair: true) } label: { Label("Check and repair files", systemImage: "checkmark.shield") }
                .disabled(mojang.busy)
            Button(role: .destructive) { confirmMicrosoftDelete = true } label: { Label("Delete from this device", systemImage: "trash") }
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

/// Valve's client files (a one-time download from Valve's update servers, checked by SteamRuntimeInstaller).
private struct CrystallSteamFiles: View {
    @ObservedObject private var dock = MadeiraDockModel.shared
    private var size: Int64 { Int64(SteamRuntimeFiles.packages.reduce(0) { $0 + $1.bytes }) }
    private var replacing: Bool { dock.clientInstalled && dock.clientUnsupportedBuild != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("One more step: Steam's files").font(.title3.weight(.bold))
            Text("Steam games need a few of Steam's own files to start. Crystall gets them from Valve once (\(CrystallLook.bytes(size))). After that you can play.")
                .font(.subheadline).foregroundStyle(.secondary)
            if dock.preparing {
                ProgressView("Getting Steam's files…").frame(maxWidth: .infinity)
            } else {
                if let error = dock.error {
                    Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
                }
                CrystallBigButton(title: dock.error == nil ? "Get Steam's files" : "Try again", symbol: "arrow.down.circle.fill") {
                    dock.prepareClient(replacing: replacing)
                }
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


// MARK: - Crystall Games: the game's settings and its touch controls

/// Reads and changes the game's library entry (LibraryEntry: what BCD keeps per game and uses at its next start).
/// Crystall Games (2026-12-15): the Switch version of a game, played in the MeloNX the player installed and set up
/// with their own Switch's files. Crystall only opens MeloNX's link for the game (melonx://game?id=<title id>, which
/// MeloNX's AppEnvironment.handleDeepLink starts, enabling JIT first when it can); the game, keys and firmware stay in MeloNX.
enum CrystallSwitchCopy {
    /// The games' Switch title ids, in MeloNX's form (Ryujinx's GameInfo: ToString("x16"), lower case).
    static func titleID(_ appID: Int) -> String? {
        switch appID {
        case CrystallGameLayouts.dungeons: return "01006c100ec08000"
        case CrystallGameLayouts.legends: return "01007c6012cc8000"
        case CrystallGameLayouts.dungeons2: return "0100a7c01b792000"
        default: return nil
        }
    }
    static func link(_ appID: Int) -> URL? { titleID(appID).flatMap { URL(string: "melonx://game?id=\($0)") } }
}

private struct CrystallSwitchCard: View {
    let appID: Int
    let title: String
    @State private var missing = false

    var body: some View {
        CrystallCard {
            Label("Switch version", systemImage: "gamecontroller.fill").font(.headline)
            Text("Plays your own Switch copy of \(title) in MeloNX. Add the game, its update, your keys and firmware in MeloNX first: Crystall only opens it.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            CrystallBigButton(title: "Play in MeloNX", symbol: "play.fill") {
                guard let url = CrystallSwitchCopy.link(appID) else { return }
                NSLog("[Crystall] Switch version of %@: opening MeloNX", title)
                UIApplication.shared.open(url) { opened in
                    if !opened { NSLog("[Crystall] MeloNX is not installed") }
                    missing = !opened
                }
            }
            if missing {
                Text("MeloNX isn't installed on this device. Install it with SideStore, then try again.")
                    .font(.footnote).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("If MeloNX opens but the game doesn't start, the game isn't in MeloNX's list yet.")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

@MainActor private enum CrystallEntry {
    static func current(_ appID: Int) -> LibraryEntry? {
        if CrystallCopy.current(appID) == .microsoft { return CrystallMojangDungeons.entry }
        return LibraryModel.shared.entries.first { $0.steamAppID == appID }
    }

    /// The stored entry, or the one BCD's Play would make for the installed game.
    static func editable(_ appID: Int, title: String) -> LibraryEntry? {
        if let entry = current(appID) { return entry }
        if CrystallCopy.current(appID) == .microsoft { return nil }
        guard let installed = SteamGamesModel.shared.games.first(where: { $0.id == appID }) else { return nil }
        return LibraryModel.shared.steamEntry(installed, title: title)
    }

    static func change(_ appID: Int, title: String, _ edit: (inout LibraryEntry) -> Void) {
        guard var entry = editable(appID, title: title) else { return }
        edit(&entry)
        LibraryModel.shared.save(entry)
    }

    /// The game's controls: its own, else the layout made for it (CrystallGameLayouts) for this screen.
    static func controls(_ appID: Int) -> [TouchControl] {
        current(appID)?.controls ?? CrystallGameLayouts.controls(appID: appID, screen: ControlPresetsModel.currentScreen()) ?? []
    }

    /// The controls show at the start: the player's choice once there is one, else shown without a controller.
    static func controlsShown(_ entry: LibraryEntry?) -> Bool {
        guard let entry, entry.controls != nil else { return GCController.controllers().isEmpty }
        return entry.touchControls
    }
}

/// The game's settings: the engine's own list for the game (BCDGamePageLive, so every choice keeps its rules and is saved
/// as the engine saves it), the important ones first and the rest under "All settings". Used from the game's next start.
struct CrystallGameSettingsCard: View {
    let game: BCDGame
    @ObservedObject private var library = LibraryModel.shared
    @State private var page = BCDGamePageLive()
    @State private var groups: [BCDGameSettingGroup] = []
    @State private var showAll = false
    @State private var info: BCDGameSetting?

    /// The important settings, in this order, with Crystall's names.
    private struct Main: Identifiable { let id: String, title: String, symbol: String }
    private static let main = [
        Main(id: "resolution", title: "Resolution", symbol: "rectangle.on.rectangle"),
        Main(id: "fps", title: "Frame rate", symbol: "speedometer"),
        Main(id: "scaling", title: "Picture", symbol: "aspectratio"),
        Main(id: "metalfx-upscale", title: "Sharper picture (MetalFX)", symbol: "sparkles"),
        Main(id: "orientation", title: "Screen", symbol: "rotate.right"),
        Main(id: "hud", title: "Show FPS", symbol: "chart.xyaxis.line"),
        Main(id: "framegen", title: "Frame generation (experimental)", symbol: "square.stack.3d.forward.dottedline"),
    ]
    /// The touch controls card has these; the rest of the engine's groups are not for these games.
    private static let elsewhere: Set<String> = ["touch", "opacity", "size", "controls.follow", "binds"]
    private static let allGroups = ["display", "direct3d", "compatibility", "controls"]

    private var settings: [BCDGameSetting] { groups.flatMap(\.settings) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Settings", systemImage: "slider.horizontal.3").font(.headline)
            ForEach(Self.main) { item in
                if let setting = settings.first(where: { $0.id == item.id }) {
                    row(setting, title: item.title, symbol: item.symbol)
                }
            }
            DisclosureGroup(isExpanded: $showAll) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(groups.filter { Self.allGroups.contains($0.id) }) { group in
                        let rest = group.settings.filter { s in
                            !Self.main.contains { $0.id == s.id } && !Self.elsewhere.contains(s.id) && Self.shown(s)
                        }
                        if !rest.isEmpty {
                            Text(group.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
                            ForEach(rest) { row($0, title: Self.clean($0.title), symbol: nil) }
                        }
                    }
                }
                .padding(.top, 8)
            } label: {
                Label("All settings", systemImage: "list.bullet").font(.subheadline.weight(.semibold))
            }
            .tint(Color(red: 0.79, green: 0.64, blue: 0.93))
            Text("Changes are used the next time the game starts. Tap ⓘ to see what a setting does.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.08)))
        .onAppear(perform: refresh)
        .onReceive(library.$entries) { _ in refresh() }
        .alert(info.map { Self.clean($0.title) } ?? "", isPresented: Binding(get: { info != nil }, set: { if !$0 { info = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(Self.clean(info?.note ?? ""))
        }
    }

    private func refresh() { groups = page.details(for: game, settings: true).groups }

    private func set(_ id: String, _ value: String) {
        page.set(id, to: value, for: game)
        refresh()
    }

    /// A choice or a switch that asks nothing first (the others are the engine's own tools).
    private static func shown(_ s: BCDGameSetting) -> Bool {
        guard s.question == nil, !s.destructive else { return false }
        switch s.kind {
        case .choice, .toggle: return true
        default: return false
        }
    }

    @ViewBuilder private func row(_ s: BCDGameSetting, title: String, symbol: String?) -> some View {
        HStack(spacing: 8) {
            switch s.kind {
            case .choice(let list):
                label(title, symbol)
                Spacer(minLength: 8)
                Picker(title, selection: Binding(get: { s.value }, set: { set(s.id, $0) })) {
                    ForEach(Self.unique(list)) { Text(Self.clean($0.label)).tag($0.value) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            case .toggle:
                Toggle(isOn: Binding(get: { s.isOn }, set: { set(s.id, $0 ? "1" : "0") })) { label(title, symbol) }
            default:
                EmptyView()
            }
            if s.note != nil {
                Button { info = s } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .disabled(s.locked != nil)
    }

    @ViewBuilder private func label(_ title: String, _ symbol: String?) -> some View {
        if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
    }

    private static func unique(_ list: [BCDGameChoice]) -> [BCDGameChoice] {
        var seen = Set<String>()
        return list.filter { $0.question == nil && seen.insert($0.value).inserted }
    }

    /// The engine's words, with Crystall's name for it.
    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "BCD's", with: "the engine's").replacingOccurrences(of: "BCD", with: "the engine")
    }
}

/// The touch controls: shown or not, size, see-through, and the editor that remaps every button.
struct CrystallControlsCard: View {
    let appID: Int
    let title: String
    @ObservedObject private var library = LibraryModel.shared
    @State private var editing = false

    private var entry: LibraryEntry? { _ = library.entries; return CrystallEntry.current(appID) }

    /// Everything stored marks the controls as chosen: the layout is written with them, so the start uses them as they are.
    private func change(_ edit: @escaping (inout LibraryEntry) -> Void) {
        let shown = CrystallEntry.controlsShown(entry)
        let controls = CrystallEntry.controls(appID)
        CrystallEntry.change(appID, title: title) { e in
            if e.controls == nil { e.controls = controls; e.touchControls = shown }
            edit(&e)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Touch controls", systemImage: "gamecontroller.fill").font(.headline)
            Text(CrystallGameLayouts.summary(appID) ?? "").font(.subheadline).foregroundStyle(.secondary)
            Toggle("Show on screen", isOn: Binding(get: { CrystallEntry.controlsShown(entry) },
                                                   set: { on in change { $0.touchControls = on } }))
            VStack(alignment: .leading, spacing: 4) {
                Text("Size of all controls: \(Int(((entry?.controlSize ?? 1) * 100).rounded())) %")
                Slider(value: Binding(get: { entry?.controlSize ?? 1 }, set: { v in change { $0.controlSize = v } }),
                       in: 0.5...2, step: 0.05)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Visibility: \(Int(((entry?.controlOpacity ?? 0.7) * 100).rounded())) %")
                Slider(value: Binding(get: { entry?.controlOpacity ?? 0.7 }, set: { v in change { $0.controlOpacity = v } }),
                       in: 0.15...1, step: 0.05)
            }
            Button { editing = true } label: {
                Label("Change buttons", systemImage: "square.grid.3x3.square").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            Text("Move them where you like during the game: game menu › Edit controls. A controller works too; the controls hide when one is connected at the start.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.08)))
        .sheet(isPresented: $editing) {
            CrystallControlsEditor(appID: appID, title: title,
                                   save: { list in change { $0.controls = list; $0.controlLayout = nil } },
                                   reset: { CrystallEntry.change(appID, title: title) { $0.controls = nil; $0.controlLayout = nil } })
        }
    }
}

/// Every control of the game's layout: which button it presses (remap), its name, its own size; add, remove, start over.
private struct CrystallControlsEditor: View {
    let appID: Int
    let title: String
    let save: ([TouchControl]) -> Void
    let reset: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var controls: [TouchControl] = []
    @State private var confirmReset = false
    /// The list was just filled (opening, or the game's layout again): nothing to save for that.
    @State private var loaded = false

    struct Pad: Identifiable { let id: String, name: String }
    static let buttons = [
        Pad(id: "A", name: "A"), Pad(id: "B", name: "B"), Pad(id: "X", name: "X"), Pad(id: "Y", name: "Y"),
        Pad(id: "LB", name: "LB · left bumper"), Pad(id: "RB", name: "RB · right bumper"),
        Pad(id: "LT", name: "LT · left trigger"), Pad(id: "RT", name: "RT · right trigger"),
        Pad(id: "D↑", name: "D-pad up"), Pad(id: "D↓", name: "D-pad down"), Pad(id: "D←", name: "D-pad left"), Pad(id: "D→", name: "D-pad right"),
        Pad(id: "L3", name: "L3 · left stick click"), Pad(id: "R3", name: "R3 · right stick click"),
        Pad(id: "View", name: "View"), Pad(id: "Menu", name: "Menu"),
        Pad(id: "LS", name: "Left stick"), Pad(id: "RS", name: "Right stick"),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($controls) { $control in
                        CrystallControlRow(control: $control)
                    }
                    .onDelete { controls.remove(atOffsets: $0); save(controls) }
                } header: {
                    Text("\(controls.count) controls")
                } footer: {
                    Text("Button: what the game gets when you press it. Name: the word on it (empty: the button's own). Swipe left to remove one.")
                }
                Section {
                    Button {
                        var c = TouchControl()
                        c.action = .pad("A")
                        c.nx = 0.5; c.ny = 0.5; c.scale = 1
                        c.face = TouchControl.Face(text: "New")
                        controls.append(c)
                        save(controls)
                    } label: { Label("Add a button (it appears in the middle; move it in the game)", systemImage: "plus.circle") }
                    Button(role: .destructive) { confirmReset = true } label: {
                        Label("Back to \(title)'s layout", systemImage: "arrow.counterclockwise")
                    }
                }
            }
            .navigationTitle("Buttons · \(title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: controls) { _, now in
                if loaded { loaded = false } else { save(now) }
            }
            .confirmationDialog("Go back to \(title)'s own layout?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Use \(title)'s layout", role: .destructive) {
                    reset()
                    fill(CrystallGameLayouts.controls(appID: appID, screen: ControlPresetsModel.currentScreen()) ?? [])
                }
            } message: { Text("Your changes to the buttons, their names and sizes are replaced.") }
        }
        .preferredColorScheme(.dark)
        .onAppear { fill(CrystallEntry.controls(appID)) }
    }

    /// Shows a list without saving it (onChange sees the change only when it is one).
    private func fill(_ list: [TouchControl]) {
        loaded = list != controls
        controls = list
    }
}

private struct CrystallControlRow: View {
    @Binding var control: TouchControl

    private var pad: String { control.action.padName ?? "A" }
    private var shown: String {
        if let text = control.face?.text, !text.isEmpty { return text }
        return pad
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(shown)
                    .font(.system(size: shown.count > 3 ? 11 : 15, weight: .heavy))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(Color.white.opacity(0.12)))
                    .overlay(Circle().stroke(Color.white.opacity(0.5)))
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Button", selection: Binding(get: { pad }, set: { control.action = .pad($0) })) {
                        ForEach(CrystallControlsEditor.buttons) { Text($0.name).tag($0.id) }
                    }
                    .pickerStyle(.menu)
                    if !["LS", "RS"].contains(pad) {
                        TextField("Name on the button", text: Binding(
                            get: { control.face?.text ?? "" },
                            set: { text in
                                var face = control.face ?? TouchControl.Face()
                                face.text = text.isEmpty ? nil : String(text.prefix(12))
                                control.face = face.isEmpty ? nil : face
                            }))
                        .textInputAutocapitalization(.words)
                    }
                }
            }
            HStack {
                Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
                Slider(value: $control.scale, in: 0.5...3, step: 0.05)
                Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
                Text("\(Int((control.scale * 100).rounded())) %").font(.caption.monospacedDigit()).frame(width: 48)
            }
        }
        .padding(.vertical, 4)
    }
}

/// What the device has for the game: JIT, memory and storage (BCD's system status).
struct CrystallDeviceCard: View {
    @ObservedObject var store: BCDStore

    var body: some View {
        let s = store.system
        VStack(alignment: .leading, spacing: 10) {
            Label("This iPad", systemImage: "ipad.landscape").font(.headline)
            line("JIT", s.jit == .on ? "On" : s.jit == .waiting ? "Turning on…" : "Off: Play turns it on", ok: s.jit == .on)
            line("Memory for games", s.memoryLimitBytes.map {
                ByteCountFormatter.string(fromByteCount: $0, countStyle: .memory) + (s.increasedMemoryLimit ? " (more memory on)" : "")
            } ?? "–", ok: s.increasedMemoryLimit)
            line("Free storage", s.freeDeviceBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "–",
                 ok: (s.freeDeviceBytes ?? 0) > 10_000_000_000)
            if let pad = s.controllerName {
                line("Controller", pad + (s.controllerBattery.map { " · \($0) %" } ?? ""), ok: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.08)))
    }

    private func line(_ name: String, _ value: String, ok: Bool) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? .green : .secondary)
            Text(name)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}


// MARK: - Crystall Games: Minecraft Dungeons from Mojang, for a Microsoft account that owns it

/// Which copy of a game Crystall's screen shows: Steam's or, for Minecraft Dungeons, the Minecraft Launcher's one that
/// Mojang serves. Kept per game; nil until the player chooses.
enum CrystallCopy: String {
    case steam, microsoft

    private static func key(_ appID: Int) -> String { "crystall.copy.\(appID)" }
    static func chosen(_ appID: Int) -> CrystallCopy? {
        UserDefaults.standard.string(forKey: key(appID)).flatMap(CrystallCopy.init(rawValue:))
    }
    static func choose(_ copy: CrystallCopy, for appID: Int) { UserDefaults.standard.set(copy.rawValue, forKey: key(appID)) }
    static func current(_ appID: Int) -> CrystallCopy {
        appID == CrystallGameLayouts.dungeons ? (chosen(appID) ?? .steam) : .steam
    }
}

struct CrystallMojangError: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

/// Mojang's files for Minecraft Dungeons: the launcher edition, as the Minecraft Launcher downloads it (plain Windows files,
/// each with its SHA-1, from piston-meta/piston-data.mojang.com). Nothing here checks or changes a license: the game itself
/// asks for the Microsoft account that owns it when it starts.
enum CrystallMojangFiles {
    static let product = URL(string: "https://piston-meta.mojang.com/v1/products/dungeons/f4c685912beb55eb2d5c9e0713fe1195164bba27/windows-x64.json")!
    static let program = "Dungeons/Binaries/Win64/Dungeons-Win64-Shipping.exe"
    static let entryKey = "crystall.dungeons.microsoft.entry"
    static var folder: URL { LibraryModel.drive.appendingPathComponent("Games/Minecraft Dungeons (Microsoft)", isDirectory: true) }
    static var recordURL: URL { folder.appendingPathComponent(".crystall-files.json") }
    static var entryID: UUID? { UserDefaults.standard.string(forKey: entryKey).flatMap(UUID.init(uuidString:)) }

    struct Item: Sendable {
        let path: String
        let url: URL
        let sha1: String
        let size: Int64
    }

    struct Manifest: Sendable {
        let files: [Item]
        let folders: [String]
        let version: String
    }

    static func readManifest() async throws -> Manifest {
        let (data, _) = try await URLSession.shared.data(from: product)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (root["dungeons"] as? [[String: Any]])?.first,
              let manifest = first["manifest"] as? [String: Any],
              let manifestURL = (manifest["url"] as? String).flatMap(URL.init(string:)) else {
            throw CrystallMojangError(text: "Mojang's list of Minecraft Dungeons' files could not be read.")
        }
        let version = (first["version"] as? [String: Any])?["name"] as? String ?? "?"
        let (listData, _) = try await URLSession.shared.data(from: manifestURL)
        guard let list = (try JSONSerialization.jsonObject(with: listData) as? [String: Any])?["files"] as? [String: Any] else {
            throw CrystallMojangError(text: "Mojang's list of Minecraft Dungeons' files could not be read.")
        }
        var files: [Item] = [], folders: [String] = []
        for (path, value) in list {
            // Only plain paths inside the game's folder
            guard !path.isEmpty, !path.hasPrefix("/"), !path.contains(".."), !path.contains("\\"),
                  let entry = value as? [String: Any], let type = entry["type"] as? String else { continue }
            if type == "directory" { folders.append(path); continue }
            guard type == "file", let raw = (entry["downloads"] as? [String: Any])?["raw"] as? [String: Any],
                  let url = (raw["url"] as? String).flatMap(URL.init(string:)), url.scheme == "https",
                  let sha1 = raw["sha1"] as? String, let size = (raw["size"] as? NSNumber)?.int64Value else { continue }
            files.append(Item(path: path, url: url, sha1: sha1.lowercased(), size: size))
        }
        guard files.contains(where: { $0.path == program }) else {
            throw CrystallMojangError(text: "Mojang's list of Minecraft Dungeons' files has no game program.")
        }
        return Manifest(files: files, folders: folders, version: version)
    }

    /// path → SHA-1 of the files already downloaded and checked
    static func readRecord() -> [String: String] {
        guard let data = try? Data(contentsOf: recordURL),
              let record = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
        return record
    }

    static func writeRecord(_ record: [String: String]) {
        if let data = try? JSONSerialization.data(withJSONObject: record) { try? data.write(to: recordURL, options: .atomic) }
    }

    static func size(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    static func freeBytes() -> Int64? {
        let probe = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return (try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    static func sha1(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = Insecure.SHA1()
        while true {
            let more: Bool = autoreleasepool {
                guard let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty else { return false }
                hasher.update(data: chunk)
                return true
            }
            if !more { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// One file: downloaded next to its place, checked against Mojang's SHA-1, then put in place.
    static func fetch(_ item: Item, into base: URL, session: URLSession, transfers: CrystallTransfers) async throws {
        let target = base.appendingPathComponent(item.path)
        let staging = target.appendingPathExtension("crystall-part")
        let fm = FileManager.default
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        var started: URLSessionDownloadTask?
        do {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                let task = session.downloadTask(with: item.url) { temporary, response, error in
                    if let error { done.resume(throwing: error); return }
                    guard let temporary, (response as? HTTPURLResponse)?.statusCode == 200 else {
                        done.resume(throwing: CrystallMojangError(text: "Mojang's server did not send \(item.path)."))
                        return
                    }
                    do {
                        try? fm.removeItem(at: staging)
                        try fm.moveItem(at: temporary, to: staging)
                        done.resume()
                    } catch {
                        done.resume(throwing: error)
                    }
                }
                started = task
                guard transfers.add(task) else { done.resume(throwing: CancellationError()); return }
                task.resume()
            }
        } catch {
            if let started { transfers.finish(started, bytes: 0) }
            try? fm.removeItem(at: staging)
            throw error
        }
        if let started { transfers.finish(started, bytes: item.size) }
        guard sha1(staging) == item.sha1 else {
            try? fm.removeItem(at: staging)
            throw CrystallMojangError(text: "\(item.path) arrived damaged. Try again.")
        }
        try? fm.removeItem(at: target)
        try fm.moveItem(at: staging, to: target)
    }
}

/// The downloads under way, for the progress and for stopping them.
final class CrystallTransfers: @unchecked Sendable {
    private let lock = NSLock()
    private var running: [Int: URLSessionDownloadTask] = [:]
    private var finished: Int64 = 0
    private var stopped = false

    func add(_ task: URLSessionDownloadTask) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if stopped { return false }
        running[task.taskIdentifier] = task
        return true
    }

    func finish(_ task: URLSessionDownloadTask, bytes: Int64) {
        lock.lock(); defer { lock.unlock() }
        running[task.taskIdentifier] = nil
        finished += bytes
    }

    var bytes: Int64 {
        lock.lock(); defer { lock.unlock() }
        return finished + running.values.reduce(0) { $0 + max($1.countOfBytesReceived, 0) }
    }

    var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }

    func stop() {
        lock.lock()
        stopped = true
        let all = Array(running.values)
        lock.unlock()
        all.forEach { $0.cancel() }
    }
}

/// Downloading, checking and removing the Microsoft copy of Minecraft Dungeons, and its library entry.
@MainActor final class CrystallMojangDungeons: ObservableObject {
    static let shared = CrystallMojangDungeons()

    enum Phase: Equatable { case none, reading, checking, downloading, paused, failed(String), ready }
    @Published private(set) var phase: Phase = .none
    @Published private(set) var done: Int64 = 0
    @Published private(set) var total: Int64 = 0
    @Published private(set) var speed: Double = 0
    @Published private(set) var version: String?
    @Published private(set) var checked = 0
    @Published private(set) var toCheck = 0

    private var work: Task<Void, Never>?
    private var transfers: CrystallTransfers?
    private var cancelling = false
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForRequest = 60
        configuration.waitsForConnectivity = true
        return URLSession(configuration: configuration)
    }()

    private init() {
        if Self.entry != nil { phase = .ready }
        else if CrystallMojangFiles.size(CrystallMojangFiles.recordURL) != nil { phase = .paused }
    }

    /// The copy's library entry, once it is complete.
    static var entry: LibraryEntry? {
        CrystallMojangFiles.entryID.flatMap { id in LibraryModel.shared.entries.first { $0.id == id } }
    }

    var busy: Bool { work != nil }
    var fraction: Double { total > 0 ? min(Double(done) / Double(total), 1) : 0 }

    /// Downloads what is missing (also after a pause or a failure). `repair` checks every file again first.
    func start(repair: Bool = false) {
        guard work == nil else { return }
        cancelling = false
        phase = .reading
        speed = 0
        work = Task { [weak self] in
            await self?.run(repair: repair)
            self?.work = nil
        }
    }

    func pause() {
        transfers?.stop()
    }

    /// Stops and removes everything downloaded so far, and the game's entry.
    func delete() {
        cancelling = true
        transfers?.stop()
        if let id = CrystallMojangFiles.entryID { LibraryModel.shared.remove(id) }
        UserDefaults.standard.removeObject(forKey: CrystallMojangFiles.entryKey)
        let folder = CrystallMojangFiles.folder
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: folder) }
        phase = .none
        done = 0
        total = 0
    }

    private func run(repair: Bool) async {
        let base = CrystallMojangFiles.folder
        let fm = FileManager.default
        do {
            let manifest = try await CrystallMojangFiles.readManifest()
            version = manifest.version
            try fm.createDirectory(at: base, withIntermediateDirectories: true)
            for folder in manifest.folders {
                try fm.createDirectory(at: base.appendingPathComponent(folder, isDirectory: true), withIntermediateDirectories: true)
            }
            var record = repair ? [:] : CrystallMojangFiles.readRecord()
            total = manifest.files.reduce(0) { $0 + $1.size }

            // Files already there in full and not yet checked (a repair, or from an earlier version): checked, not downloaded again
            let unchecked = manifest.files.filter {
                record[$0.path] != $0.sha1 && CrystallMojangFiles.size(base.appendingPathComponent($0.path)) == $0.size
            }
            if !unchecked.isEmpty {
                phase = .checking
                toCheck = unchecked.count
                checked = 0
                for item in unchecked {
                    if cancelling { return }
                    let url = base.appendingPathComponent(item.path)
                    let sum = await Task.detached(priority: .userInitiated) { CrystallMojangFiles.sha1(url) }.value
                    if sum == item.sha1 { record[item.path] = item.sha1 }
                    checked += 1
                }
                CrystallMojangFiles.writeRecord(record)
            }

            let missing = manifest.files.filter {
                !(record[$0.path] == $0.sha1 && CrystallMojangFiles.size(base.appendingPathComponent($0.path)) == $0.size)
            }
            let already = total - missing.reduce(0) { $0 + $1.size }
            done = already
            let need = total - already
            if need > 0, let free = CrystallMojangFiles.freeBytes(), free < need + 1_000_000_000 {
                throw CrystallMojangError(text: "Not enough free space: Minecraft Dungeons needs \(CrystallLook.bytes(need)) more, "
                                               + "and this iPad has \(CrystallLook.bytes(free)) free.")
            }

            if !missing.isEmpty {
                phase = .downloading
                let transfers = CrystallTransfers()
                self.transfers = transfers
                let progress = Task { [weak self] in
                    var last = already, lastTime = Date()
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        guard let self else { return }
                        let now = already + transfers.bytes
                        let seconds = Date().timeIntervalSince(lastTime)
                        if seconds > 0 { self.speed = self.speed * 0.6 + Double(max(now - last, 0)) / seconds * 0.4 }
                        self.done = min(now, self.total)
                        last = now; lastTime = Date()
                    }
                }
                defer { progress.cancel() }
                let session = self.session
                // The biggest first, four at a time
                var queue = missing.sorted { $0.size > $1.size }[...]
                try await withThrowingTaskGroup(of: CrystallMojangFiles.Item.self) { group in
                    func next() {
                        guard let item = queue.popFirst() else { return }
                        group.addTask {
                            try await CrystallMojangFiles.fetch(item, into: base, session: session, transfers: transfers)
                            return item
                        }
                    }
                    for _ in 0..<4 { next() }
                    while let item = try await group.next() {
                        record[item.path] = item.sha1
                        CrystallMojangFiles.writeRecord(record)
                        next()
                    }
                }
                self.transfers = nil
            }

            try makeEntry(base: base)
            done = total
            phase = .ready
            BCDContentLog.write("[crystall-dungeons] Microsoft copy ready, version \(manifest.version)")
        } catch {
            transfers = nil
            if cancelling { return }
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                phase = .paused
            } else {
                phase = .failed(error.localizedDescription)
                BCDContentLog.write("[crystall-dungeons] download stopped: \(error.localizedDescription)")
            }
        }
    }

    private func makeEntry(base: URL) throws {
        let program = base.appendingPathComponent(CrystallMojangFiles.program)
        var entry = try Self.entry ?? LibraryModel.inspect(program)
        entry.title = "Minecraft Dungeons"
        entry.folderBytes = total
        LibraryModel.shared.save(entry)
        UserDefaults.standard.set(entry.id.uuidString, forKey: CrystallMojangFiles.entryKey)
    }
}

/// The Microsoft copy's part of the Dungeons screen: download, progress and Play.
struct CrystallMicrosoftDungeons: View {
    @ObservedObject var store: BCDStore
    @ObservedObject private var mojang = CrystallMojangDungeons.shared
    @State private var confirmCancel = false

    private var game: BCDGame? {
        CrystallMojangFiles.entryID.flatMap { id in store.games.first { $0.id == BCDLiveID.local(id) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch mojang.phase {
            case .none:
                Text("Minecraft Dungeons with your Microsoft account").font(.title3.weight(.bold))
                Text("For Minecraft Dungeons bought from the Minecraft Launcher or minecraft.net. Crystall downloads the official game files from Mojang, as the Minecraft Launcher does.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("The first time it starts, the game asks you to sign in with the Microsoft account that owns it. Copies from the Microsoft Store or Game Pass may not count: the game decides.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("About 5.8 GB" + (CrystallMojangFiles.freeBytes().map { " · Free on this device: \(CrystallLook.bytes($0))" } ?? ""))
                    .font(.footnote).foregroundStyle(.secondary)
                CrystallBigButton(title: "Download", symbol: "arrow.down.circle.fill") { mojang.start() }
            case .reading:
                HStack(spacing: 10) { ProgressView(); Text("Getting Mojang's list of files…") }
            case .checking:
                Text("Checking files").font(.title3.weight(.bold))
                ProgressView(value: mojang.toCheck > 0 ? Double(mojang.checked) / Double(mojang.toCheck) : 0)
                Text("\(mojang.checked) of \(mojang.toCheck)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            case .downloading, .paused, .failed:
                Text(mojang.phase == .downloading ? "Downloading Minecraft Dungeons" : "Download stopped").font(.title3.weight(.bold))
                ProgressView(value: mojang.fraction)
                HStack {
                    Text("\(CrystallLook.bytes(mojang.done)) of \(CrystallLook.bytes(mojang.total))")
                    Spacer()
                    if mojang.phase == .downloading, mojang.speed > 0 { Text("\(CrystallLook.bytes(Int64(mojang.speed)))/s") }
                }
                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                if case .failed(let reason) = mojang.phase {
                    Text(reason).font(.footnote).foregroundStyle(.red)
                }
                HStack(spacing: 12) {
                    Button {
                        if mojang.phase == .downloading { mojang.pause() } else { mojang.start() }
                    } label: {
                        Label(mojang.phase == .downloading ? "Pause" : (mojang.phase == .paused ? "Continue" : "Try again"),
                              systemImage: mojang.phase == .downloading ? "pause.fill" : "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button(role: .destructive) { confirmCancel = true } label: {
                        Label("Cancel", systemImage: "xmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                Text("Keep Crystall open while it downloads. A stopped download goes on where it was.")
                    .font(.footnote).foregroundStyle(.secondary)
            case .ready:
                CrystallBigButton(title: "Play", symbol: "play.fill") { if let game { store.actions?.play(game) } }
                    .disabled(game == nil)
                Text("Ready to play · Microsoft copy" + (mojang.version.map { " · Mojang build \($0.prefix(8))" } ?? ""))
                    .font(.footnote).foregroundStyle(.secondary)
                Text("The first time, sign in with your Microsoft account in the game. Without Minecraft Dungeons on that account, the game says so.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Stop and remove the download?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { mojang.delete() }
        } message: {
            Text("What has been downloaded so far is deleted.")
        }
    }
}
