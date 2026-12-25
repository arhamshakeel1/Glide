<p align="center"><img src="Resources/design/Glide.svg" width="112" alt="Glide icon"></p>
<h1 align="center">Glide</h1>
<p align="center">Your trackpad's edges, turned into controls.</p>
<p align="center">macOS 14 or later &nbsp;·&nbsp; Apple silicon &nbsp;·&nbsp; Swift, SwiftUI and AppKit &nbsp;·&nbsp; <a href="CHANGELOG.md">Version 1.6.3</a></p>

<p align="center"><img src="docs/images/trackpad.svg" width="640" alt="A trackpad: brightness on the left edge, volume on the right, buttons along the top, video along the bottom and shapes in the middle"></p>

Glide is a menu bar app for the Mac. Slide along an edge of the trackpad to change the volume or brightness, or to move through a video. Hold a key and the top becomes a row of buttons, and the middle reads shapes you draw.

## Features

- **Edges as sliders.** Volume, brightness, keyboard light, scrolling, zoom, tabs, apps, desktops, undo, media and video. Each has its own sensitivity and width.
- **Two taps to mute** on the volume edge.
- **A row of buttons** along the top while the key is held.
- **Shapes.** Teach Glide a shape with three drawings and give it an action.
- **Layouts for single apps**, with ready templates.
- **Haptic feedback and an indicator** on the screen while you slide.
- **Practice**, where nothing affects your Mac.
- **Private.** No account, no analytics, no network features. Touches are read as they happen and never stored.

## Install

1. [Build Glide](#build) or take `Glide.app` from the newest folder in `Releases`, and put it into Applications.
2. Open it and follow the introduction. macOS asks for [one permission](docs/PERMISSIONS.md).
3. Try it in Settings › Practice.

If macOS says the app can't be checked, Control-click it and choose Open. Glide is signed with a local certificate and isn't notarized.

> [!WARNING]
> Always quit Glide before you change its permission. Removing the permission while Glide runs can freeze input.

**Update:** double-click `Update Glide.command`. It checks the newest build, asks Glide to quit and swaps the app. Settings and layouts stay, and the old version is kept in `Recovery`.

**Remove:** turn off Open at login, quit Glide, then delete the app and `~/Library/Application Support/Glide`. Run `defaults delete app.glide.trackpad` and remove Glide from the permission list.

## Build

Needs Apple's Command Line Tools with the macOS 26.5 SDK. Xcode isn't needed, and there is nothing to download.

| Command | What it does |
| --- | --- |
| `make check` | Runs all offline checks |
| `make pictures` | Draws the interface into pictures, to look at a change |
| `make version V=1.7.0` | Sets the next version everywhere |
| `make release` | Builds and signs the app into `Releases` |

None of these starts Glide, reads the trackpad or changes a setting. `make release` needs the signing certificate and a clean commit.

## Project layout

| Folder | Holds |
| --- | --- |
| `Sources` | The app, in [eight modules](docs/ARCHITECTURE.md) |
| `Offline` | The checks, with a pretend trackpad and Mac |
| `Render`, `MenuTest`, `Trial` | Pictures of the interface, a click test of the panel, Practice on its own |
| `Scripts` | Build, checks, updater and the reviewed lists |
| `Resources` | Icon, app information, texts |
| `docs` | [Architecture](docs/ARCHITECTURE.md) · [Safety](docs/SAFETY.md) · [Permissions](docs/PERMISSIONS.md) · [Templates](docs/TEMPLATES.md) · [Layout files](docs/LAYOUT_FORMAT.md) · [Status](docs/STATUS.md) · [GitHub](docs/GITHUB.md) |

Want to change something? Start with [CONTRIBUTING](CONTRIBUTING.md).

## Credits

An independent app made by [Arham Shakeel](https://github.com/arhamshakeel1). Shape matching builds on published work named in the app, and other notes are in [NOTICES](NOTICES.md).

© 2026 Arham Shakeel. All rights reserved.
