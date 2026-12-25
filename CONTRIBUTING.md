# Making changes

## The short way

1. Change the code.
2. `make check`, and `make pictures` if it can be seen.
3. For a new version: `make version V=1.7.0`, then describe the change in [CHANGELOG](CHANGELOG.md).
4. Commit, then `make release`. Install with `Update Glide.command`.
5. Send it to GitHub, as described in [GITHUB](docs/GITHUB.md).

## Where to change what

| To change | Look in |
| --- | --- |
| Menu bar panel | `Sources/GlideUI/Panel.swift` |
| Settings pages | `Sources/GlideUI/SettingsPanes.swift`, `OtherPanes.swift`, `LayoutsPane.swift` |
| Colors, spacing, cards, motion | `Sources/GlideUI/DesignKit.swift` |
| The sign on the screen | `Sources/GlideUI/HUD.swift`, sizes in `Sources/GlideCore/Indicator.swift` |
| Defaults for a new setup | `Sources/GlideUI/Preferences.swift` |
| How a gesture is understood | `Sources/PadCore/Reducer.swift`, areas in `Geometry.swift` |
| What an action does | `Sources/GlideCore/ActionRunner.swift`, names in `Sources/PadCore/ActionCatalog.swift` |
| Templates for apps | `Sources/PadCore/Templates.swift` |

## Rules

- [SAFETY](docs/SAFETY.md) comes first. The user's control of the Mac outranks every feature.
- A change in behavior gets a check in `Offline/main.swift`.
- Interface parts come from `DesignKit.swift`, so pages keep lining up.
- Never commit layouts, keys, pictures of a real screen or personal paths.

## When a build stops

- **A new source file** has to be named in `Scripts/gate/app.json`, and in `programs.json` if the checks or pictures use it.
- **"Not on the reviewed list"** means the change uses something new from macOS. `make inspect` lists what the app uses. If the new entry is expected, add it to `Scripts/gate/app-symbols.txt` with a line saying why. If it isn't, change the code. Never loosen a rule to get past it.
- **Waiting for the signing key** means macOS wants the Mac unlocked and the key allowed.
