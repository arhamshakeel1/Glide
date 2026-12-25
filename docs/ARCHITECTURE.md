# Architecture

| Module | Holds | Touches the Mac |
| --- | --- | --- |
| `PadCore` | Geometry, layouts, actions, the gesture reducer, shape recognition, templates, storage | No |
| `MacInput` | The engine and its lock, event filter logic, capture life cycle | No |
| `GlideCore` | Runs actions, coordinates a slide, decides what the indicator shows and when a tick is due | No |
| `TouchBridge` (C, Objective-C) | Loads the private touch, brightness, Dock and lock interfaces and checks every record | Yes |
| `MacCapture` | The live trackpad, event filter and permission | Yes |
| `MacActions` | Volume, brightness, keys, media, haptics, behind `SystemPort` | Yes |
| `GlideUI` | Menu bar panel, settings, indicator, Practice | Windows only |
| `GlideApp` | `main.swift` | Starts the app |

The first three are pure. `Offline/main.swift` tests them with a fake clock, trackpad and Mac, so no test can move anything real.

## A touch, start to finish

1. MultitouchSupport calls the bridge on its own thread. Bad counts, states or coordinates cancel the gesture.
2. `InputEngine` runs the reducer under one lock. The reducer decides everything and is deterministic.
3. The event filter asks the same engine whether to pass or hold back a click. When in doubt it passes.
4. Effects go to a serial queue. The ticket and the front app are checked again right before anything is sent.
5. A 0.1 second watchdog runs only while the key is held, and lets go if frames stop.

Coordinates are normalized: origin top left, x right, y down. Drawing, hit testing, accessibility and Practice share `RegionMap`.

## Private interfaces

Public API can't give finger positions while another app is in front. Glide uses MultitouchSupport, and also DisplayServices, CoreBrightness, `CoreDockSendNotification` and `SACLockScreenImmediate`.

- They are looked up by name at run time. A missing one turns its feature off with an explanation.
- The touch record is undocumented, so a macOS update can change it. Glide then rejects the frames and stops itself.
- This rules out the Mac App Store and the App Sandbox.
- Tested on macOS 27.3, Apple silicon, with the built-in trackpad. Nothing else is confirmed.

## The reviewed lists

`Scripts/gate/` names every source file, import, library and symbol the app may use. A build that uses anything else stops. This keeps a small change from quietly gaining access to something new. How to update them: [CONTRIBUTING](../CONTRIBUTING.md#when-a-build-stops).
