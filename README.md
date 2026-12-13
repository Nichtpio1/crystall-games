<p align="center"><img src="branding/crystall-icon.png" width="160" alt="Crystall icon"></p>

<h1 align="center">Crystall Games</h1>

<p align="center">
<b>Minecraft Legends, Minecraft Dungeons and Minecraft Dungeons II on iPad and iPhone, inside Crystall.</b><br><br>
<a href="https://github.com/Nichtpio1/crystall-games/actions/workflows/build-ipa.yml"><img src="https://github.com/Nichtpio1/crystall-games/actions/workflows/build-ipa.yml/badge.svg?branch=main" alt="Engine build"></a>
</p>

---

## What this is

[Crystall](https://github.com/Nichtpio1/crystall-ios) is a Minecraft launcher for iPad and iPhone. It plays
**Minecraft: Java Edition** with mods, a Microsoft account, controllers and on-screen controls.

**Crystall Games is the part of Crystall that plays the other Minecraft games**, the ones made for Windows:

| Game | Kind | Steam |
| --- | --- | --- |
| **Minecraft Legends** | Action strategy (2023) | [store page](https://store.steampowered.com/app/1928870/) |
| **Minecraft Dungeons** | Dungeon crawler (2020) | [store page](https://store.steampowered.com/app/1672970/) |
| **Minecraft Dungeons II** | Dungeon crawler (2026) | [store page](https://store.steampowered.com/app/1912410/) |

None of these games was ever made for iOS. Crystall Games runs their **Windows version** on your iPad: it is
a Windows compatibility engine that Crystall loads when you tap **Play** on one of the three games in
Crystall's sidebar.

You never install Crystall Games on its own. It is built here, and **Crystall's own build puts it into
Crystall.app**, so on your device it's all one app: Crystall.

## Why "Crystall Games", and why a repository of its own

- **One app instead of two.** Sideloading with a free Apple ID allows only three apps at once. So the games
  don't get an app of their own: they live in Crystall, next to Minecraft Java, in the same sidebar and in
  the same style.
- **A completely different engine.** Minecraft Java runs on Java. These three games are Windows programs for
  x86 processors with DirectX graphics. Running them needs Wine (Windows), FEX (x86 code on Apple's ARM
  chips), DXMT (DirectX on Metal) and a Steam client: millions of lines of code that Minecraft Java never
  needs.
- **The engine takes hours to build.** Building LLVM, Wine and FEX on GitHub's Macs takes several hours,
  while a Crystall beta takes about 15 minutes. As one build, every small Crystall fix would wait hours.
  So the engine is built here, on its own schedule, and every Crystall build picks up the newest finished
  engine.
- **The name.** It's the games part of Crystall, so it's called Crystall Games and has Crystall's End
  Crystal logo. It is based on an open-source project whose licence says a fork must not use that
  project's name or logo as its own (see [Licence](#licence)).

## What you need

- **Crystall** from [its SideStore source](https://github.com/Nichtpio1/crystall-ios#install), version
  **1.0b31 or newer** (the first with the games in the sidebar)
- **iOS or iPadOS 18 or newer.** Crystall itself runs from iOS 14, but the engine needs iOS 18.
- **JIT turned on** with StikDebug, exactly like for Minecraft Java. Without JIT the game code can't be
  translated, so the games don't start.
- **The Steam version of the game**, bought on your Steam account.
- **A device with an M-series chip** is strongly recommended (iPad Pro or iPad Air from M1 on). Older chips
  and devices with little memory will be very slow or run out of memory.
- **Free storage** for the game itself, several gigabytes per game.

### Why only Steam

Copies from the **Minecraft Launcher, the Microsoft Store or Xbox Game Pass** are encrypted so they only run
on a Windows PC that holds that account's licence. Crystall Games does not and will not break that
encryption. Steam copies have no such encryption, so the engine can download and run them the way a PC does.
If you own a game only through the Minecraft Launcher, you'd need to buy it again on Steam to play it here.

## How to play

1. Open **Crystall** with JIT (StikDebug).
2. In the sidebar, below **Profiles**, tap **Minecraft Legends**, **Minecraft Dungeons** or
   **Minecraft Dungeons II**.
3. Tap **Play**. The game engine opens over Crystall.
4. The first time: **sign in to Steam** there, then **download** the game.
5. Start the game. The recommended settings for it are switched on by themselves.
6. The **Crystall** button in the bottom-left corner takes you back to the launcher.

Each game's page in Crystall also has **Get it on Steam** (opens the game on Steam), the steps above and
what is known about how well the game runs.

## How well it runs

| Game | State |
| --- | --- |
| Minecraft Dungeons II | Reaches the main menu in tests; graphics glitches and a low frame rate |
| Minecraft Legends | Not tested on a device yet |
| Minecraft Dungeons | Not tested on a device yet |

These are big PC games running through several translation layers on a tablet. Expect them to be slower
than on a PC, and expect bugs. Tips:

- **Lower the resolution in the game's own graphics settings.** Legends and Dungeons start with MetalFX
  upscaling, which scales a smaller picture up to your screen, so a lower resolution costs little
  sharpness and gives more frames per second.
- **Close other apps** before you play, so the game gets as much memory as possible.
- **Use a game controller** if you have one; these games are made for one.
- **Keep the iPad plugged in and cool.** It slows itself down when it gets hot.

## If something goes wrong

| Crystall says | What it means |
| --- | --- |
| **Game engine missing** | This Crystall build has no engine: it was built before the engine was published, or the download failed during the build. A later Crystall update adds it. |
| **JIT is off** | Start Crystall with StikDebug, then tap Play again. |
| **The game engine needs iOS 18 or newer** | The engine can't run on this iOS version. |
| **The game engine didn't start** | Loading the engine failed. Please open an [issue](https://github.com/Nichtpio1/crystall-games/issues) with the error text, your device and your iOS version. |

If a game crashes or stays black: lower its resolution, close other apps and try again. If it keeps
happening, open an issue and say what you saw.

## How it works

```
Crystall.app
├── Crystall                      the launcher (Minecraft Java)
├── CrystallGamesEngine.dylib     the engine, loaded only when you tap Play
├── CrystallGamesEngine.plist     the engine's version
├── GamesFrameworks/              the engine's frameworks
└── ...                           the engine's other files: Wine, the graphics libraries, settings
```

1. **Here**, every push to `main` builds the engine with GitHub Actions
   ([`build-ipa.yml`](.github/workflows/build-ipa.yml)): LLVM, Wine, FEX, DXMT, MoltenVK, Mesa and the
   Swift app code. The finished engine is published as
   [`CrystallGamesEngine.zip`](https://github.com/Nichtpio1/crystall-games/releases/tag/engine) under the
   release `engine`, which each new build replaces.
2. **In Crystall's build**, [`scripts/games_engine.sh`](https://github.com/Nichtpio1/crystall-ios/blob/main/scripts/games_engine.sh)
   downloads that zip and turns the engine's program into a library, `CrystallGamesEngine.dylib` (the same
   trick LiveContainer uses to run one app inside another). It puts the engine's files beside Crystall's,
   adds what the engine needs to Crystall's Info.plist (Steam's download servers, background audio and
   downloads, the local network for JIT pairing) and signs everything. If anything goes wrong, it removes
   everything it added, and Crystall is built without the games but never broken.
3. **In the app**, tapping Play loads the library, starts the engine through its entry point
   `CrystallGamesEntry` and shows the engine's screens over Crystall. The engine is told its own build
   number, not Crystall's, because its game fixes are switched on by engine build number.

When a game runs, **Wine** provides Windows, **FEX** translates the game's x86-64 code into ARM64 code for
the Apple chip while it runs (that's what JIT is needed for), and **DXMT** turns the game's Direct3D 11
graphics into Metal. Steam sign-in and downloads are built into the engine.

### Build numbers

Engine builds count up from 1010 (1009 plus the GitHub run number), version `0.1.<build>`. The games'
recommended settings switch fixes on from certain build numbers, and this numbering keeps them on.

## What's in this repository

| Folder | What it is |
| --- | --- |
| `app/Madeira/` | The engine's app code (Swift, Objective-C, C): Steam sign-in and downloads, the game library, settings, JIT, starting Wine. `MadeiraApp.swift` has `CrystallGamesEntry`, the entry point Crystall calls. |
| `wine/`, `FEX/`, `dxmt/`, `madeira-dock/` | The Wine, FEX, DXMT and Steam host forks (git submodules) |
| `build/` | Build scripts for each part (Wine, FEX, DXMT, Mesa, MoltenVK, FFmpeg, GnuTLS, ...) |
| `recommended/` | Recommended settings per game, including Minecraft Legends and Minecraft Dungeons |
| `tests/host/` | Checks that run on any computer (Python) |
| `branding/` | The Crystall logo |
| `.github/workflows/build-ipa.yml` | The engine build |

## Changes compared with the project it's forked from

- **Made for Crystall:** the app is an engine that Crystall loads (`CrystallGamesEntry`) instead of an app
  of its own, and it's published for Crystall's build instead of as an `.ipa` to install.
- **Recommended settings for Minecraft Legends and Minecraft Dungeons**, found by Steam app ID and folder
  name, with MetalFX upscaling on.
- **Crystall's name and End Crystal logo**; update checks look at this repository.
- **A faster build:** 645 build steps that only checked text in other games' code are gone, and BCD's
  remaining checks warn instead of stopping the build (several read documents BCD's public repository
  doesn't include).
- **Only what the three games need is built:** LLVM is built with just the libraries DXMT's shader
  converter uses (no machine-code generator, debug info, LTO or JIT; if anything turns out to be missing,
  the build falls back to all of LLVM). Not built any more: the opt-in second build of Wine's 64-bit DLLs,
  LuaJIT (LÖVE games), Direct3D 8, DirectDraw and DXMT's Direct3D 9 for 64-bit games, the test programs,
  BCD's smoke tests and the Epic Games host. Legends needs DirectX 12 and Dungeons DirectX 11, so both stay.
- The extra workflow that published an AltStore source is gone (Crystall has its own source).

Every change is in this repository's commit history.

## Licence

Crystall Games is free software under the **GNU General Public License, version 3 or later**
([`LICENSE`](LICENSE), [`COPYING`](COPYING)). It is a modified fork of BCD and Madeira; their terms and the
names of everyone whose work is in it stay with the files: [`LICENSE-BCD.md`](LICENSE-BCD.md),
[`LICENSE-EXCEPTION.md`](LICENSE-EXCEPTION.md), [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md) and
[`LICENSES/`](LICENSES). Crystall Games is not BCD and isn't supported by BCD's authors.

The main parts it's built from:

| Part | What it does | Licence |
| --- | --- | --- |
| [Wine](https://www.winehq.org) | Runs Windows programs | LGPL-2.1 (this fork GPL-3.0) |
| [FEX-Emu](https://github.com/FEX-Emu/FEX) | Translates x86 code to ARM64 | MIT (changes GPL-3.0) |
| [DXMT](https://github.com/3Shain/dxmt) | Direct3D 11 on Metal | MIT (changes GPL-3.0) |
| [MoltenVK](https://github.com/KhronosGroup/MoltenVK), [Mesa](https://mesa3d.org) | Vulkan and OpenGL on Metal | Apache-2.0, MIT |
| [FFmpeg](https://ffmpeg.org) | Video and sound in games | LGPL-2.1 |
| [GnuTLS](https://gnutls.org), [FreeType](https://freetype.org) | Secure connections and fonts for Wine | LGPL-2.1, FreeType licence |
| [Wine Mono](https://gitlab.winehq.org/mono/wine-mono) | .NET for Windows programs | MIT and others |
| [StikJIT](https://github.com/StikDebug/StikJIT), [idevice](https://github.com/jkcoxson/idevice) | JIT and device pairing | MPL-2.0, MIT |

Every other component and its licence is in [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md).

---

<sub>Crystall and Crystall Games are not made by, approved by or connected to Mojang Studios or Microsoft.
Minecraft, Minecraft Legends and Minecraft Dungeons are trademarks of Mojang Synergies AB, and Steam is a
trademark of Valve Corporation. You need your own copy of each game.</sub>
