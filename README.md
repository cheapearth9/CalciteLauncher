# CalciteLauncher

A Minecraft: Java Edition launcher for iPad and iPhone, with the Modrinth App's interface.

CalciteLauncher is a fork of the [Modrinth App](https://github.com/modrinth/code) that runs the game with the [Amethyst](https://github.com/AngelAuraMC/Amethyst-iOS) engine. It is not affiliated with Modrinth, Mojang or Microsoft.

> **Status: early.** Minecraft launches, including with mods (tested with Fabric 1.21.11 on an iPad). Much of the rest has had little or no device testing.

## Features

- Modrinth's instances, mod and modpack browser, and live log
- Java 8, 17, 21 and 25 bundled
- Fabric, Quilt, Forge and NeoForge (Quilt, Forge and NeoForge are untested)
- Renderer choice (Automatic, MobileGlues, ANGLE, GL4ES) and resolution scale
- AirPlay: on moves the game to the TV and keeps the controls on the device; off is plain screen mirroring (new, untested)
- Touch controls from Amethyst, hidden while you use a mouse or controller
- Microsoft and offline accounts
- Game folders in `Documents/CalciteLauncher`, visible in the Files app

## Installing

Requires iOS or iPadOS 16 or later and **JIT**. Download from [Releases](https://github.com/cheapearth9/CalciteLauncher/releases/latest):

| File | For |
| --- | --- |
| `CalciteLauncher-unsigned.ipa` | Sideloading (SideStore, LiveContainer and similar). Enable JIT with StikDebug. |
| `CalciteLauncher-Jailbreak.ipa` | TrollStore or jailbroken devices. Enables JIT by itself. |

## Known limitations

- The game can be started once per app session. Close and reopen the app to play again.
- The Stop button cannot end a running game.
- Some of Minecraft's own log lines are missing from the live log.
- CurseForge is not supported.

## Accounts

- **Microsoft:** sign in through Safari, then paste the final address back into the app.
- **Offline:** any 3-16 character username, for singleplayer and offline-mode servers only.

## Building

GitHub Actions builds both IPAs on every push to `main` and publishes them as a release. The full steps, including the game engine and Java runtimes, are in [`.github/workflows/ios.yml`](.github/workflows/ios.yml).

## Credits and license

GPL-3.0-only. Built on the [Modrinth App](https://github.com/modrinth/code), [Amethyst-iOS](https://github.com/AngelAuraMC/Amethyst-iOS) and PojavLauncher, with AirPlay code ported from MeloNX and AirKit. See [NOTICE.md](NOTICE.md). Modrinth's name and logo belong to Modrinth. Minecraft is a trademark of Mojang AB.
