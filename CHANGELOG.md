# Changelog

Newest first. The number in brackets is the build.

## 1.6.3 (15), 25 December 2026

**Privacy & About says who made Glide.** "An independent app made by Arham Shakeel", with a link that opens the GitHub page in your browser when you click it. Glide itself still has no network features.

## 1.6.2 (14), 25 December 2026

**The mute sign is plain.** No color and no words, only the speaker symbol in the middle of the same sign the volume uses. A slash means muted. The menu panel's muted mark lost its red too.

## 1.6.1 (13), 25 December 2026

**No more alert when you slide along the bottom.** Where there is no video, on the desktop or in other apps, nothing happens and nothing is shown. In a browser whose video isn't selected, the reason waits in the menu panel and goes away once a video is found.

**A new menu panel.** The pad lies on the same evening picture as the rest of the app, with the app's icon, its state and one round button to pause. Below are sensitivity and width for the part you click, then Settings. The layout row and the Practice button are gone. Layouts are under the three dots, Practice is in Settings.

**The mute sign** appears where every other sign does, in the same size. Red is muted, blue is sound on. While muted, the panel shows it in red, and a click there turns the sound back on.

**No motion in Activation.** Slide an edge and Hold the key change at once.

## 1.6.0 (12), 25 December 2026

**The left and right edges run from the very bottom to the very top.** The top row and the bottom edge lie between them. In a corner your direction decides: up or down is the side, along is the bottom.

**Transitions rebuilt.** Before, an old page and the new one could be read on top of each other, and cards slid through one another. Now the old one is gone before the new one comes in, drawers open and close without anything showing through, and the page no longer jumps sideways.

**Clearer to read.** Darker pages, distinct cards, brighter supporting text and stronger lines and pictures, in dark and light.

**Menu panel.** Sensitivity and edge width are always there. Everything you can click lights up and lifts under the pointer. The sides are drawn at full height.

**Fewer options.** Eight pages instead of twelve. Gone: quarter steps, keyboard shortcuts, tint, panel backgrounds, indicator size and style, percentage switch, start area, one tap to play, and the pointer note. Top Row is now in Edges, Templates in Layouts, and About with Privacy.

**What a new setup starts with.** The left, right and bottom edges work without the key. The buttons on top do nothing until you hold it. Two taps on the volume edge mute. Haptic feedback is Medium. Settings you already made stay as they are.

## 1.5.1 (11), 25 December 2026

**Two taps on the volume edge mute without the key.** Tap twice at the very edge, quickly and with one finger. If Tap to click is on, the first tap still clicks where the pointer is. The second doesn't, so nothing is opened by a double click. A switch in the edge's Options turns it off.

## 1.5.0 (10), 25 December 2026

**A slide across the whole edge is the whole video.** Before, every slide moved a fixed 90 to 100 seconds, however long the video was. Now a slide across the pad runs from the start to the end, and a shorter one moves in proportion from where you are. Works on YouTube once *Use the video's length* is on, and for tracks in Music and Spotify. The video follows about three times a second and lands within a few seconds of what is shown. It stops one second before the end, so the next video doesn't start.

**Tap the volume edge twice to mute.** Twice again brings the sound back. Hold the key while tapping. It can be turned off in the edge's Options.

**A calmer menu panel.** One line says whether Glide is ready and how to start. The pad shows your levels. Click an edge for its sensitivity. Everything else is in Settings or under the three dots.

**Settings rebuilt.** Quiet sidebar, soft cards, two by two where it helps, and values lined up on the right. Activation is now a choice between two pictures, with one line for the key. Long explanations are gone or one click away.

**Motion.** The sidebar highlight moves to the page you choose, pages and details fade, pictures show what they do under the pointer, levels count up and down, and the indicator grows in. With Reduce Motion everything changes at once.

**Where things went.** Haptic feedback: the three dots in the panel, or Feedback. Width, reset and works alone: Edges & Corners and Activation. Health details and tools: Privacy, under Details.

**Still open.** Removing Glide's permission while it runs can freeze input. Quit Glide first.

## 1.4.0 (9), 25 December 2026

**Video in browsers is stricter.** Before every key, Glide now checks that a video player it knows has the keyboard. If it can't tell, it sends nothing and says *Focus the video first*. Click the video once, then slide.

**The real time of a YouTube video, if you allow it.** A second switch under Video in Browsers lets Glide read the focused player's position and length. The indicator then runs with the video. Without it you see what was asked for, such as −15 s. This has been tested with a stand-in, not yet with YouTube.

**Haptic feedback.** Off, Light, Medium or Strong, in the panel and in Feedback. Off for everyone until you choose. macOS has no strength setting, so the levels differ in how many taps you get.

**New menu panel.** Live levels, whether Glide is active, which layout applies and why, and the settings people change most.

**New settings pages.** Activation, Edges & Corners, Top Row and Feedback. Every page that changes a layout says which one.

**Also new**
- The top edge can be one slider. Your buttons are kept and come back.
- Quarter steps, always or while holding another key.
- The indicator is one steady capsule, warm for light and cool for sound. It can sit at the top, center or bottom.
- Muting shows a small sign in the upper right, and the menu bar symbol shows when sound is muted, whoever muted it.
- Optional keyboard shortcuts for volume, brightness, mute and play. Off by default.
- The action chooser starts with suggestions and says what each action does.
- Practice says what to do next. New actions: Hide App, Next Window of App.
- The panel can have a drawn or a solid background.

**Not in this version**
- **Holding the pointer still.** macOS can only stop it for every mouse and trackpad at once, and it could stay stuck. The setting says so.
- Window and Dock swipes with two fingers, resizing two windows together, Magic Mouse, and brightness of monitors that need special commands.

**Still open.** Removing Glide's permission while it runs can freeze input. Quit Glide first.

Opening these layouts in 1.3.1 works, but it ignores a top slider and drops it when it saves.

## 1.3.1 (8), 25 December 2026

**Fixed: nothing in the menu panel worked.** Any click inside the panel closed it before the button or slider could act, so Glide's windows couldn't be opened from the menu bar. macOS reports clicks on the panel as clicks elsewhere while Glide's event filter runs, and Glide believed it. Now it looks at where the click was.

Windows opened from the panel also come to the front when macOS declines to switch apps.

Why it was missed: the panel had only been checked as a picture. `Scripts/render_views.py --menu` now runs the real menu bar code and clicks every way out of it. With the old rule that test fails in 14 places.

## 1.3.0 (7), 25 December 2026

**New menu panel.** It shows what each edge does, by name. Click an edge to change its sensitivity and width right there. Reset puts back only those two. It says which layout you're adjusting, and a drag is one undo.

**Slide without the key, if you want.** Off until you turn it on for single edges in General. It starts only at the very edge and only along it. Resting, tapping, typing, two fingers and moving inward do nothing. Buttons, shapes and corners always need the key. The pointer moves with your finger.

**Media Strip.** A new choice for an edge: tap its thirds for previous, play or pause, and next, and slide to skip or change track. The middle needs two taps unless you change that. The indicator counts steps, because players don't tell Glide the real time.

**Also new**
- Corners: tap one twice while holding the key. Set them in Layouts, under Whole Pad.
- Seven window actions that use Apple's own tiling shortcuts (macOS 15 or later).
- A slide can be limited to the lower part of a side edge. Left and right can be swapped.
- Skipping stops if a text field is active in the app.
- The settings window opens where you left it.

**Fixed.** Labels that were cut off or out of line in General, Templates, Practice, Help and the sidebar.

**Not in this version**
- **Holding the pointer still.** The only ways found disconnect the pointer for the whole Mac or keep moving it back. If Glide stopped at the wrong moment, you could be left without a pointer.
- **Vibration.** The timing is written and tested, but nothing uses it.

**Still open.** Removing Glide's permission while it runs can freeze input. Quit Glide first.

Layouts made with the new options open in 1.0.4, but it ignores what it doesn't know and drops it when it saves.

## 1.0.4 (6), 25 December 2026

**Choose from the top row by sliding.** Hold your key, slide across the top row, then lift to choose. Slide out of the row, add a finger, press Escape or rest too long to cancel. Taps and presses work as before.

**Steadier indicator.** The icons no longer move, the full name has its own line, and a small mark follows your finger. Level bars are empty at zero.

**Tidier windows and menu.** Grouped sidebar with colored symbols, the editor always beside or under the pad, a live sample in Appearance, Practice shows what lifting would choose, a gear in the menu, and a new dark icon.

**Safer**
- Starting Glide never changes your layouts. 1.0.3 could turn on the video slider by itself. If it did, that slider stays until you change it, because Glide can't tell who chose it. Turning it off can't bring back what was there before.
- Skipping video in browsers is **off** until you allow it in General, under Video. It works only in the exact browsers Glide knows. Apple TV, IINA and VLC work as before.
- If Glide loses its permission or its event filter, it stops and waits for **Resume**, even after waking or getting the permission back.
- Updates check your certificate, never force Glide to quit, leave it closed, and keep the version you had in `Recovery`.

**Quit Glide before you change its permission.** Removing it while Glide runs can freeze input. This is not fixed. Glide now stops as soon as it notices, but it may take several seconds to notice.

**Not tested on a real trackpad or screen.** No CPU or battery measurement.

## 1.0.3 (5), 25 December 2026
The same app as build 4, signed with the owner's own certificate so macOS can recognise later versions.

**New: Skip Through Video.** Hold the key and slide along the bottom edge. Right skips forward, left skips back, and the indicator shows which way.
- Uses the front app's own skip keys: arrow keys in browsers and IINA, ⇧⌘ and an arrow in Apple TV, ⌥⌘ and an arrow in VLC. How far each step goes is up to the player, usually 5 or 10 seconds.
- It is on in the Everything layout if that layout's bottom edge was unused. Other layouts don't change. Turn it off or change it in Layouts.
- In other apps it sends nothing and says why, because arrow keys there would move your text cursor or selection.

**Limits.** Click the video once if nothing moves: some players listen only when they have focus. QuickTime Player isn't supported, because its arrow keys move a single frame. Not yet tried on a real video.

## 1.0.2 (3), 25 December 2026
Maintenance update to 1.0.1. Same design, gestures, sliders, shapes, templates and settings.

**Removed**
- All vibration, and its setting. Glide no longer contains any code that can make the trackpad vibrate.
- All pointer correction, and its setting. The pointer always moves normally. The layout editor also no longer changes the pointer's shape over a divider.

**Fixed**
- A Scroll slider that was cancelled never told the app the scroll had ended.
- A saved pause was applied after capture had already started. It now opens nothing.
- Pushing the pointer inward from an edge could start a slider. The first clear movement must now follow the edge.
- A missed release of the key is noticed and ends the hold.
- Two copies started at the same moment could both quit, or both stay. Exactly one stays.
- Stopping is safer when a touch or key event arrives at the same time.
- Slow actions no longer pile up. After 32 waiting, the hold ends.

**Lighter**
- Moving the pointer no longer wakes Glide's event filter at all.
- While the key isn't held, touches are looked at only when a finger comes or goes.
- The indicator redraws only what changed. Unused layouts are dropped from memory.

**Changed on purpose**
- If macOS stops the event filter because of a delay, Glide stays stopped and says so. Choose Resume. 1.0.1 restarted it silently.
- Apple silicon only. 1.0.1 also ran on Intel Macs.

**Not measured.** CPU, memory and real gestures were not tested on hardware. The offline checks cover the logic, not the feel.

## 1.0.1 (2), 25 December 2026
- Practice and the introduction use far less CPU while a finger moves: about 7% and 3% of a core, down from 35% and 34%
- Test copies never open the real trackpad

## 1.0 (1), 25 December 2026
First build.

- Sliders on three edges, one to eight top buttons, and shapes taught from three samples
- 11 sliders, 42 templates, layouts per app, import and export
- Practice, trackpad check, diagnostics and built in help

**Known limits.** Signed for local use, not notarized. Uses private macOS interfaces. Seek works with Music and Spotify. Only built-in trackpad data was seen on real hardware. English only.
