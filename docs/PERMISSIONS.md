# Permissions

| Access | Why | Without it |
| --- | --- | --- |
| System & App Protection Override (Accessibility before macOS 27) | Notice the held key in other apps, keep a tap on the pad from also clicking, send shortcuts, and check that a video is focused | Editing and Practice work. Nothing happens in other apps |
| Automation for Music or Spotify | Only the Seek slider. macOS asks on first use | Seek explains itself. Everything else works |

Glide never asks for Screen Recording, Full Disk Access or Input Monitoring. Reading touches needed no permission on macOS 27.3.

For video in browsers Glide looks at the focused control and what contains it: only its kind and its name in the page's code. With *Show the video's own time* it also reads that player's position and length. Never text, titles, addresses or history.

Key presses reach the event filter so typing can cancel the pad. Glide compares the key code with Escape and keeps nothing.

Glide never grants itself access. The owner does that. An ad hoc signature changes with every build, so macOS may treat a rebuild as a new app. If the permission is removed while Glide runs, it stops its filter within about 5 seconds.
