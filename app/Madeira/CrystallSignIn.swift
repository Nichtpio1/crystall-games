// SPDX-License-Identifier: GPL-3.0-only
// Crystall Games: the Microsoft sign-in of the Minecraft games.
//
// Minecraft Legends opens the sign-in page in the browser of Steam's overlay, which the Dock does not have; "Link accounts" loaded for
// ever. crystall-overlay-x64.dll (crystall-overlay/overlay.c) takes the overlay's place in the game and leaves the page here. iOS shows it
// in its own sign-in sheet (ASWebAuthenticationSession): the password stays between the player and Microsoft, and only the address the
// page ends on comes back, which goes to the game. Neither address is logged.

import AuthenticationServices
import Foundation
import UIKit

@MainActor
final class CrystallSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = CrystallSignIn()

    /// The folder under drive_c the game's side writes into (overlay.c, FOLDER).
    static let folder = "ProgramData/Crystall/SignIn"
    static let library = "crystall-overlay-x64.dll"
    static let steamLibrary = "gameoverlayrenderer64.dll"
    static let steamBackup = "gameoverlayrenderer64.steam.dll"

    private var watch: Task<Void, Never>?
    private var sheet: ASWebAuthenticationSession?
    private var turn = 0

    // MARK: Before the start

    /// Puts the stand-in into Steam's folder for a Minecraft game and Valve's own file back for every other one, then watches for pages.
    func prepare(appID: Int, drive: URL) {
        watch?.cancel(); watch = nil
        sheet?.cancel(); sheet = nil
        let requests = drive.appendingPathComponent(Self.folder, isDirectory: true)
        try? FileManager.default.removeItem(at: requests)
        let wanted = CrystallGameLayouts.has(appID)
        do {
            let there = try Self.place(wanted: wanted, steam: drive.appendingPathComponent(SteamRuntimeFiles.relativeRoot, isDirectory: true),
                                       ours: Bundle.main.resourceURL?.appendingPathComponent("arm64ec-windows/" + Self.library))
            if wanted { LogStore.shared.log("[sign-in] \(there ? "the Microsoft page can be shown" : "the overlay's stand-in is missing in this build")") }
            guard there else { return }
        } catch {
            LogStore.shared.log("[sign-in] the overlay's stand-in could not be put in place: \(error.localizedDescription)")
            return
        }
        watch = Task { [weak self] in
            var seen = false, waited = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 400_000_000)
                if wine_process_is_running() != 0 { seen = true } else if seen { break }
                waited += 1
                if !seen && waited > 750 { break }   // five minutes without a session: the start was given up
                self?.look(in: requests, drive: drive)
            }
            guard !Task.isCancelled else { return }
            self?.sheet?.cancel(); self?.sheet = nil
            try? FileManager.default.removeItem(at: requests)
        }
    }

    /// True when the stand-in is in Steam's folder afterwards.
    nonisolated static func place(wanted: Bool, steam: URL, ours: URL?) throws -> Bool {
        let fm = FileManager.default
        let target = steam.appendingPathComponent(steamLibrary), backup = steam.appendingPathComponent(steamBackup)
        let marker = Data("[crystall-overlay]".utf8)
        let current = try? Data(contentsOf: target, options: .mappedIfSafe)
        let isOurs = current?.range(of: marker) != nil
        guard wanted else {
            if isOurs {
                try fm.removeItem(at: target)
                if fm.fileExists(atPath: backup.path) { try fm.moveItem(at: backup, to: target) }
            }
            return false
        }
        guard let ours, let bytes = try? Data(contentsOf: ours), bytes.range(of: marker) != nil,
              fm.fileExists(atPath: steam.path) else { return false }
        if isOurs, current == bytes { return true }
        if current != nil, !isOurs {
            if fm.fileExists(atPath: backup.path) { try fm.removeItem(at: backup) }
            try fm.moveItem(at: target, to: backup)
        }
        try bytes.write(to: target, options: .atomic)
        return true
    }

    // MARK: While the game runs

    /// What the game left: the protocol it takes back ("-" for none) and the page.
    struct Request: Equatable {
        var scheme: String?
        var page: URL
    }

    nonisolated static func request(_ text: String) -> Request? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 2, lines[1].utf8.count <= 8192, let page = URL(string: lines[1]),
              let kind = page.scheme?.lowercased(), kind == "https" || kind == "http",
              let host = page.host?.lowercased(), !host.isEmpty, page.user == nil else { return nil }
        // Microsoft's own pages end on the game's protocol; so does any page that names one as the place it returns to.
        let back = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name.lowercased() == "redirect_uri" }?.value
        if let own = back?.range(of: "://").map({ String(back![..<$0.lowerBound]) }), isGameScheme(own) { return Request(scheme: own, page: page) }
        let microsoft = ["live.com", "xboxlive.com", "microsoft.com", "microsoftonline.com", "xbox.com", "minecraft.net"]
        if kind == "https", isGameScheme(lines[0]), microsoft.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return Request(scheme: lines[0], page: page)
        }
        return Request(scheme: nil, page: page)
    }

    nonisolated static func isGameScheme(_ s: String) -> Bool {
        guard let first = s.unicodeScalars.first, s.utf8.count <= 100, CharacterSet(charactersIn: "a"..."z").contains(first) else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789+-.")
        return s.unicodeScalars.allSatisfy { allowed.contains($0) } && !["http", "https", "file", "javascript", "about", "data"].contains(s)
    }

    private func look(in folder: URL, drive: URL) {
        guard UIApplication.shared.applicationState == .active,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names.filter({ $0.hasSuffix(".ask") }).sorted() {
            let file = folder.appendingPathComponent(name)
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            try? FileManager.default.removeItem(at: file)
            let answer = folder.appendingPathComponent(String(name.dropLast(4)) + ".answer")
            guard let request = Self.request(text) else {
                LogStore.shared.log("[sign-in] something that is not a web page was left")
                Self.write("", to: answer)
                continue
            }
            if let scheme = request.scheme {
                show(request.page, scheme: scheme, answer: answer)
            } else {
                // Any other page: the question every Windows program's page gets (LibraryModel.watchOpenURL).
                Self.write("", to: answer)
                let pages = drive.appendingPathComponent(BCDOpenURL.folder, isDirectory: true)
                try? FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
                try? Data((request.page.absoluteString + "\n").utf8)
                    .write(to: pages.appendingPathComponent(String(name.dropLast(4)) + ".url"), options: .atomic)
            }
        }
    }

    private func show(_ page: URL, scheme: String, answer: URL) {
        sheet?.cancel()
        let host = page.host ?? "?"
        turn += 1
        let mine = turn
        let session = ASWebAuthenticationSession(url: page, callbackURLScheme: scheme) { [weak self] back, error in
            let text = back?.absoluteString ?? ""
            let code = (error as NSError?)?.code ?? 0
            DispatchQueue.main.async {
                LogStore.shared.log("[sign-in] \(host): \(text.isEmpty ? "closed without signing in (\(code))" : "signed in")")
                Self.write(text, to: answer)
                if let self, self.turn == mine { self.sheet = nil }
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        sheet = session
        LogStore.shared.log("[sign-in] the game opens \(host)")
        if !session.start() {
            LogStore.shared.log("[sign-in] iOS did not open the page")
            sheet = nil
            Self.write("", to: answer)
        }
    }

    nonisolated private static func write(_ text: String, to file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: file, options: .atomic)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.bcdAppScenes
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.keyWindow ?? scene?.windows.first ?? ASPresentationAnchor()
    }
}
