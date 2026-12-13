# Crystall Games

The game engine behind the **Minecraft Legends**, **Minecraft Dungeons** and **Minecraft Dungeons II** pages
of [Crystall](https://github.com/Nichtpio1/crystall-ios), the Minecraft launcher for iPad and iPhone.

It runs the Windows versions of these games on iOS: Wine for Windows, FEX for the x86 code, and a
Direct3D-to-Metal layer for the graphics. It is not an app of its own. Crystall's build puts it into
Crystall, and the games open from Crystall's sidebar.

## What you need

- **Crystall** on an iPad or iPhone with iOS 18 or newer, installed with SideStore
- **JIT** turned on (StikDebug), like for Minecraft Java
- The **Steam version** of the game. Copies from the Minecraft Launcher, the Microsoft Store or Game Pass
  are encrypted for Windows and cannot run here.

## How to play

1. Open Crystall and pick Minecraft Legends, Minecraft Dungeons or Minecraft Dungeons II in the sidebar.
2. Tap **Play**. The engine opens inside Crystall.
3. Sign in to Steam there once, download the game and start it.
4. **‹ Crystall** takes you back to the launcher.

## State

| Game | State |
| --- | --- |
| Minecraft Dungeons II | Reaches the main menu in BCD's tests; graphics glitches and a low frame rate |
| Minecraft Legends | Not tested on a device yet |
| Minecraft Dungeons | Not tested on a device yet |

Legends and Dungeons start with MetalFX upscaling: a lower resolution in the game's own settings gives
more frames per second, and the engine scales the picture up to the screen.

## Builds

Every push to `main` builds the engine on GitHub Actions and publishes it as
[`CrystallGamesEngine.zip`](https://github.com/Nichtpio1/crystall-games/releases/tag/engine) under the
`engine` release. Crystall's next build picks it up from there. The first build takes several hours
(LLVM, Wine and FEX are compiled).

## Licence

Free software under the GNU General Public License, version 3 (`LICENSE`). Crystall Games is a modified
fork of BCD and Madeira; their own terms and credits stay with their files (`LICENSE-BCD.md`,
`LICENSE-EXCEPTION.md`, `THIRD-PARTY-NOTICES.md`, `LICENSES/`), and the changes are in this repository's
history. It is not BCD, and it is not made by, approved by or connected to Mojang or Microsoft.
Minecraft is a trademark of Mojang Synergies AB.
