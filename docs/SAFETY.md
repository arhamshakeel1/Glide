# Safety

Glide reads the trackpad and can send keys, so it is built to do nothing when in doubt. The user's control of the Mac outranks every feature.

## What always holds

- **The pointer is never moved, hidden, held or restyled.** macOS offers no way to hold it for one device that also ends by itself if the app stops, so Glide leaves that out.
- **Ordinary clicks pass through.** One click may be held back without the key: the one that belongs to the second tap of a mute, for 0.35 seconds, and never while a finger is down.
- **A second finger yields to macOS at once.** A resting finger never becomes a command.
- **Checked right before sending.** The gesture must still be active and the same app in front. Otherwise nothing is sent.
- **Browser video is off until allowed.** A key is sent only when a player Glide knows has the keyboard, and that is checked before every key.
- **Imported layouts run nothing** and can't switch on anything that needs the user's own yes.
- **If the permission or the event filter is lost, Glide stops** and stays off until Resume.
- **No network, drivers, administrator rights or system settings.** Touches, typed text, window titles and page addresses are never recorded.
- **Haptic feedback** uses Apple's documented call, in one file. It never plays in Practice or after a finger has lifted.

## How it is enforced

- The logic is separate from everything that touches the Mac, and is tested with a pretend trackpad, clock and Mac.
- The checks run in a sandbox and include planted faults that have to be caught.
- Every file, import, library and symbol the app uses is on a reviewed list in `Scripts/gate`. Anything else stops the build.
- Nothing in `make check`, `make pictures` or `make release` starts Glide or reads the trackpad.

## Known risk

Removing Glide's permission while it runs can freeze input. Always quit Glide first.
