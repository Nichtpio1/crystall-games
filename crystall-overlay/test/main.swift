// SPDX-License-Identifier: GPL-3.0-only
// The app side's rules (CrystallSignIn.swift), compiled with small stand-ins for the rest of the app and run on a Mac.
import Foundation
import UIKit

final class LogStore { static let shared = LogStore(); func log(_ s: String) { print(s) } }
enum CrystallGameLayouts { static func has(_ id: Int?) -> Bool { id == 1928870 } }
enum SteamRuntimeFiles { static let relativeRoot = "Program Files (x86)/Steam" }
enum BCDOpenURL { static let folder = "ProgramData/BCD/OpenURL" }
extension UIApplication { var bcdAppScenes: [UIWindowScene] { connectedScenes.compactMap { $0 as? UIWindowScene } } }
func wine_process_is_running() -> Int32 { 0 }

var fails = 0
func check(_ what: String, _ ok: Bool) { print((ok ? "ok   " : "FAIL ") + what); if !ok { fails += 1 } }

let scheme = "ms-xal-00000000445d26cc"
let live = "https://login.live.com/oauth20_authorize.srf?client_id=1&redirect_uri=https%3A%2F%2Fsisu.xboxlive.com%2Fconnect%2Foauth%2FXboxLive&state=x"
let own = "https://login.live.com/oauth20_authorize.srf?client_id=1&redirect_uri=\(scheme)%3A%2F%2Fauth&state=x"
check("Microsoft's page with the game's protocol", CrystallSignIn.request("\(scheme)\n\(live)\n")?.scheme == scheme)
check("a page that names the protocol itself", CrystallSignIn.request("-\n\(own)\n")?.scheme == scheme)
check("Microsoft's page without a protocol is a plain page", CrystallSignIn.request("-\n\(live)\n").map { $0.scheme == nil } == true)
check("another page is a plain page", CrystallSignIn.request("\(scheme)\nhttps://example.com/shop\n").map { $0.scheme == nil } == true)
check("a look-alike host is a plain page", CrystallSignIn.request("\(scheme)\nhttps://evil-live.com/x\n").map { $0.scheme == nil } == true)
check("not a page", CrystallSignIn.request("\(scheme)\nfile:///x.html\n") == nil && CrystallSignIn.request("") == nil && CrystallSignIn.request("a") == nil)
check("https is never handed back", CrystallSignIn.request("https\n\(live)\n").map { $0.scheme == nil } == true)

let fm = FileManager.default
let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let steam = base.appendingPathComponent("Steam"), ours = base.appendingPathComponent("ours.dll")
try fm.createDirectory(at: steam, withIntermediateDirectories: true)
let target = steam.appendingPathComponent(CrystallSignIn.steamLibrary), backup = steam.appendingPathComponent(CrystallSignIn.steamBackup)
let valve = Data("valve".utf8), stand = Data("x[crystall-overlay]y".utf8), newer = Data("x[crystall-overlay]z".utf8)
try valve.write(to: target)
check("a build without it changes nothing", try CrystallSignIn.place(wanted: true, steam: steam, ours: ours) == false && Data(contentsOf: target) == valve)
try stand.write(to: ours)
check("put in place, Valve's kept", try CrystallSignIn.place(wanted: true, steam: steam, ours: ours) && Data(contentsOf: target) == stand && Data(contentsOf: backup) == valve)
try newer.write(to: ours)
check("a newer one replaces it, Valve's still kept", try CrystallSignIn.place(wanted: true, steam: steam, ours: ours) && Data(contentsOf: target) == newer && Data(contentsOf: backup) == valve)
check("another game gets Valve's back", try CrystallSignIn.place(wanted: false, steam: steam, ours: ours) == false && Data(contentsOf: target) == valve && !fm.fileExists(atPath: backup.path))
check("and again nothing to do", try CrystallSignIn.place(wanted: false, steam: steam, ours: ours) == false && Data(contentsOf: target) == valve)
try fm.removeItem(at: base)
print("\(fails) failures")
exit(fails == 0 ? 0 : 1)
