# CalciteLauncher

A Minecraft: Java Edition launcher for iPhone and iPad, built on the Modrinth App's interface.

> **Status: early development.** The app is being ported to iOS. It does not launch Minecraft yet.

## Goals

- Modrinth's UI and Rust backend, running on iOS through Tauri 2
- Amethyst's JVM, LWJGL and touch controls to run the game
- Java 25 (plus 8, 17 and 21)
- Mod and modpack installer with both Modrinth and CurseForge
- Renderer selection and resolution scale
- AirPlay / external display output
- JIT via LiveContainer + StikDebug

## Accounts

- **Microsoft:** sign in through Safari, then paste the final address back into the app.
- **Offline:** any 3-16 character username. Works in singleplayer and on offline-mode servers only.

## Installing

Every push to `main` builds an unsigned IPA and posts it under **Releases**. Sideload it with SideStore or LiveContainer, and enable JIT with StikDebug.

## Building

Needs macOS with Xcode, Rust 1.95, Node with pnpm, and JDK 17:

```sh
pnpm install
cd apps/app
pnpm dlx @tauri-apps/cli@2 ios init
pnpm dlx @tauri-apps/cli@2 ios build
```

## Credits and license

CalciteLauncher is a fork of the [Modrinth App](https://github.com/modrinth/code) and is licensed under GPL-3.0-only. It is not affiliated with Modrinth, and Modrinth's name and branding have been removed. Game runtime components are planned to come from [Amethyst-iOS](https://github.com/AngelAuraMC/Amethyst-iOS) and PojavLauncher. Minecraft is a trademark of Mojang AB.
