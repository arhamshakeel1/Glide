import Foundation

public struct PadTemplate: Identifiable, Sendable {
    /// How the shortcuts were established. Nothing here claims more than was checked.
    public enum Evidence: String, Sendable {
        case menuFile = "Read from the installed app’s menu file"
        case appBundle = "Read from the installed app’s own key table"
        case documented = "Published defaults, not checked on this Mac"
        case builtIn = "Uses Glide’s own actions"
    }
    public let id: String, name: String, summary: String
    public let isApp: Bool
    public let bundleIDs: [String]
    public let evidence: Evidence
    /// Differences and cautions shown before applying.
    public let note: String?
    public let layout: PadLayout
}

public enum TemplateLibrary {
    private static func act(_ id: String, _ title: String? = nil, _ symbol: String? = nil) -> PadButton { PadButton(.init(id), title: title, symbol: symbol) }
    private static func key(_ k: String, _ title: String, _ symbol: String) -> PadButton {
        PadButton(.init("keystroke", .init(key: KeyStroke(parsing: k))), title: title, symbol: symbol)
    }
    private static func ks(_ k: String) -> ActionBinding { .init("keystroke", .init(key: KeyStroke(parsing: k))) }
    private static func pair(_ n: String, _ p: String, _ step: Double = 0.2) -> Rail { .pair(ks(n), ks(p), step: step) }
    private enum G { case circle, check, z, up, down, left, right, caret, ell }
    private static func g(_ s: G, _ a: ActionBinding, _ what: String) -> PadShape {
        let (n, p): (String, [[Vec2]]) = switch s {
        case .circle: ("Circle", ShapeLibrary.circleSamples); case .check: ("Check mark", ShapeLibrary.checkSamples); case .z: ("Z", ShapeLibrary.zSamples)
        case .up: ("Swipe up", ShapeLibrary.upSamples); case .down: ("Swipe down", ShapeLibrary.downSamples)
        case .left: ("Swipe left", ShapeLibrary.leftSamples); case .right: ("Swipe right", ShapeLibrary.rightSamples)
        case .caret: ("Caret", ShapeLibrary.caretSamples); case .ell: ("L", ShapeLibrary.lSamples)
        }
        return PadShape("\(n) · \(what)", a, samples: p)
    }
    private static func app(_ id: String, _ name: String, _ bundles: [String], _ ev: PadTemplate.Evidence, _ summary: String, _ top: [PadButton],
                            _ l: Rail, _ r: Rail, _ b: Rail = .off, _ shapes: [PadShape], note: String? = nil) -> PadTemplate {
        PadTemplate(id: id, name: name, summary: summary, isApp: true, bundleIDs: bundles, evidence: ev, note: note,
                    layout: PadLayout(name: name, appBundleID: bundles.first, buttons: top, left: l, right: r, bottom: b, shapes: shapes, templateID: id))
    }
    private static func general(_ id: String, _ name: String, _ summary: String, _ top: [PadButton], _ l: Rail, _ r: Rail, _ b: Rail = .off,
                                _ shapes: [PadShape], note: String? = nil) -> PadTemplate {
        PadTemplate(id: id, name: name, summary: summary, isApp: false, bundleIDs: [], evidence: .builtIn, note: note,
                    layout: PadLayout(name: name, buttons: top, left: l, right: r, bottom: b, shapes: shapes, templateID: id))
    }
    private static let undo = ActionBinding("undo"), redo = ActionBinding("redo")

    public static let all: [PadTemplate] = apps + generals

    public static let apps: [PadTemplate] = [
        app("claude", "Claude", ["com.anthropic.claudefordesktop"], .documented, "Start and find chats without leaving the conversation.",
            [key("cmd+n", "New Chat", "square.and.pencil"), key("cmd+k", "Search", "magnifyingglass"), key("cmd+.", "Sidebar", "sidebar.left")],
            Rail(.scroll), Rail(.volume), .off, [g(.check, ks("cmd+n"), "new chat"), g(.z, undo, "undo")],
            note: "Nothing here sends a message. Sidebar uses ⌘., which can differ between versions."),
        app("chatgpt", "ChatGPT", ["com.openai.chat"], .documented, "New chats, search and the message field.",
            [key("cmd+n", "New Chat", "square.and.pencil"), key("cmd+k", "Search", "magnifyingglass"), key("shift+escape", "Focus Input", "text.cursor")],
            Rail(.scroll), Rail(.zoom), .off, [g(.circle, ks("cmd+k"), "search"), g(.z, undo, "undo")],
            note: "Newer ChatGPT apps share Codex’s identifier. If this layout never becomes active, use the Codex template."),
        app("codex", "Codex", ["com.openai.codex"], .appBundle, "Threads, projects and the command menu.",
            [key("cmd+n", "New Thread", "plus.bubble"), key("cmd+p", "Search Files", "doc.text.magnifyingglass"), key("cmd+k", "Commands", "command"), key("cmd+shift+s", "Sidebar", "sidebar.left")],
            Rail(.scroll), pair("cmd+opt+[", "cmd+opt+]"), .off, [g(.ell, ks("cmd+shift+e"), "file tree"), g(.caret, ks("ctrl+`"), "terminal")],
            note: "The right slider moves between threads. Nothing submits a prompt."),
        app("safari", "Safari", ["com.apple.Safari"], .documented, "Every page and tab control on one row.",
            [act("back"), act("forward"), act("reload"), act("newTab"), act("closeTab"), act("reopenTab", "Reopen"), act("reader", "Reader")],
            Rail(.scroll), Rail(.zoom), Rail(.switchTabs), [g(.circle, .init("tabOverview"), "tab overview"), g(.up, .init("newTab"), "new tab"), g(.down, .init("closeTab"), "close tab")],
            note: "Reader only responds on pages that offer it."),
        app("chrome", "Chrome", ["com.google.Chrome"], .documented, "Tabs, bookmarks and the address bar.",
            [act("back"), act("forward"), act("reopenTab", "Reopen"), key("cmd+l", "Address", "character.cursor.ibeam"), key("cmd+opt+b", "Bookmarks", "bookmark")],
            Rail(.scroll), Rail(.zoom), Rail(.switchTabs), [g(.up, .init("newTab"), "new tab"), g(.circle, .init("reload"), "reload")]),
        app("xcode", "Xcode", ["com.apple.dt.Xcode"], .documented, "Build, jump and move through editor history.",
            [key("cmd+b", "Build", "hammer"), key("cmd+0", "Navigator", "sidebar.left"), key("cmd+shift+o", "Quick Open", "doc.text.magnifyingglass"), key("cmd+ctrl+left", "Back", "chevron.left"), key("cmd+ctrl+right", "Forward", "chevron.right")],
            Rail(.scroll), Rail(.undoRedo), Rail(.switchTabs), [g(.ell, ks("cmd+shift+y"), "debug area"), g(.check, ks("cmd+b"), "build")]),
        app("vscode", "VS Code", ["com.microsoft.VSCode"], .documented, "Files, commands and the terminal panel.",
            [key("cmd+p", "Quick Open", "doc.text.magnifyingglass"), key("cmd+shift+p", "Commands", "command"), key("ctrl+`", "Terminal", "terminal"), key("cmd+b", "Sidebar", "sidebar.left")],
            Rail(.scroll), Rail(.zoom), Rail(.switchTabs), [g(.z, undo, "undo"), g(.ell, ks("cmd+shift+e"), "explorer")]),
        app("cursor", "Grok Build (Cursor)", ["com.todesktop.230313mzl4w4u92"], .documented, "File search, chat and sidebar.",
            [key("cmd+p", "Find File", "doc.text.magnifyingglass"), key("cmd+l", "Chat", "bubble.left.and.text.bubble.right"), key("cmd+b", "Sidebar", "sidebar.left")],
            Rail(.scroll), Rail(.undoRedo), Rail(.switchTabs), [g(.caret, ks("cmd+shift+p"), "commands"), g(.z, undo, "undo")],
            note: "Cursor appears as “Grok Build” in the Finder. Both names are the same app. No prompt is sent."),
        app("terminal", "Terminal", ["com.apple.Terminal"], .menuFile, "Tabs, find and marks. Never runs a command.",
            [act("newTab"), key("cmd+f", "Find", "magnifyingglass"), key("ctrl+cmd+l", "Clear Screen", "eraser")],
            Rail(.scroll), pair("cmd+down", "cmd+up"), Rail(.switchTabs), [g(.up, .init("newTab"), "new tab")],
            note: "Clear Screen keeps the scrollback. The right slider jumps between command marks."),
        app("finder", "Finder", ["com.apple.finder"], .menuFile, "Move around folders and preview files.",
            [act("back"), key("cmd+up", "Parent Folder", "arrow.up.square"), act("forward"), key("space", "Quick Look", "eye"), key("cmd+j", "View Options", "slider.horizontal.3")],
            Rail(.scroll), pair("cmd+1", "cmd+3", 0.3), .off, [g(.up, ks("cmd+up"), "parent folder"), g(.ell, ks("cmd+2"), "list view"), g(.circle, ks("cmd+i"), "get info")],
            note: "The right slider switches between icons and columns."),
        app("mail", "Mail", ["com.apple.mail"], .menuFile, "Drafts, search and mailboxes. Nothing is ever sent.",
            [key("cmd+n", "New Draft", "square.and.pencil"), key("cmd+opt+f", "Search", "magnifyingglass"), key("cmd+r", "Reply Draft", "arrowshape.turn.up.left")],
            Rail(.scroll), pair("ctrl+cmd+[", "ctrl+cmd+]"), .off, [g(.check, ks("cmd+shift+u"), "mark read or unread"), g(.circle, ks("cmd+shift+n"), "get new mail")],
            note: "Reply opens a draft. The right slider changes mailbox."),
        app("notes", "Notes", ["com.apple.Notes"], .menuFile, "Capture, tick off and find.",
            [key("cmd+n", "New Note", "square.and.pencil"), key("cmd+shift+l", "Checklist", "checklist"), key("cmd+opt+f", "Search Notes", "magnifyingglass"), act("undo")],
            Rail(.scroll), Rail(.zoom), .off, [g(.check, ks("cmd+shift+l"), "checklist"), g(.z, undo, "undo")]),
        app("messages", "Messages", ["com.apple.MobileSMS"], .documented, "Move between conversations. Nothing is ever sent.",
            [key("cmd+n", "New Conversation", "square.and.pencil"), key("cmd+f", "Search", "magnifyingglass")],
            Rail(.scroll), Rail(.switchTabs), .off, [g(.circle, ks("cmd+f"), "search")],
            note: "The right slider moves through conversations with ⌃⇥."),
        app("music", "Music", ["com.apple.Music"], .menuFile, "Transport, seeking and the playing song.",
            [act("previousTrack"), act("playPause"), act("nextTrack"), key("cmd+l", "Current Song", "music.note")],
            Rail(.seek), Rail(.volume), .off, [g(.circle, ks("cmd+opt+u"), "playing next"), g(.ell, ks("cmd+opt+m"), "MiniPlayer")],
            note: "Shuffle has no keyboard shortcut in Music, so Current Song takes its place. Seeking asks once for permission to control Music."),
        app("spotify", "Spotify", ["com.spotify.client"], .documented, "Transport, search and shuffle.",
            [act("previousTrack"), act("playPause"), act("nextTrack"), key("cmd+k", "Search", "magnifyingglass"), key("cmd+s", "Shuffle", "shuffle")],
            Rail(.seek), Rail(.volume), .off, [g(.check, ks("cmd+k"), "search")],
            note: "Seeking asks once for permission to control Spotify."),
        app("photos", "Photos", ["com.apple.Photos"], .menuFile, "Browse, inspect and rotate.",
            [key("left", "Previous", "chevron.left"), key("right", "Next", "chevron.right"), key("cmd+i", "Info", "info.circle"), key("cmd+r", "Rotate", "rotate.left")],
            Rail(.scroll), Rail(.zoom), .off, [g(.right, ks("right"), "next"), g(.left, ks("left"), "previous")]),
        app("pages", "Pages", ["com.apple.iWork.Pages"], .menuFile, "Style and comment while you write.",
            [key("cmd+b", "Bold", "bold"), key("cmd+i", "Italic", "italic"), key("cmd+shift+k", "Comment", "text.bubble")],
            Rail(.undoRedo), Rail(.zoom), .off, [g(.z, undo, "undo"), g(.ell, ks("cmd+opt+i"), "inspector")]),
        app("keynote", "Keynote", ["com.apple.iWork.Keynote"], .menuFile, "Run a presentation from the pad.",
            [key("cmd+opt+p", "Play", "play.rectangle"), key("left", "Previous Slide", "chevron.left"), key("right", "Next Slide", "chevron.right"), key("escape", "End", "xmark.rectangle")],
            Rail(.volume), Rail(.zoom), .off, [g(.circle, ks("cmd+shift+n"), "new slide")],
            note: "Previous and Next move slides while presenting. In the editor the arrow keys move the selected object."),
        app("numbers", "Numbers", ["com.apple.iWork.Numbers"], .menuFile, "Sheets, find and formatting.",
            [key("cmd+f", "Find", "magnifyingglass"), key("cmd+opt+i", "Format", "paintbrush"), key("cmd+shift+n", "Add Sheet", "plus.rectangle")],
            Rail(.scroll), Rail(.zoom), pair("cmd+shift+[", "cmd+shift+]"), [g(.z, undo, "undo")],
            note: "The bottom slider changes sheet with ⇧⌘[ and ⇧⌘], which follow Apple’s documentation."),
        app("finalcut", "Final Cut Pro", ["com.apple.FinalCut"], .documented, "Playback and frame-accurate stepping.",
            [key("left", "Frame Back", "backward.frame"), key("space", "Play", "playpause"), key("right", "Frame Forward", "forward.frame")],
            pair("shift+left", "shift+right", 0.08), Rail(.zoom), .off, [g(.z, undo, "undo"), g(.circle, ks("shift+z"), "fit timeline")],
            note: "The left slider steps ten frames at a time."),
        app("logic", "Logic Pro", ["com.apple.logic10"], .documented, "Transport, cycle and the playhead.",
            [key(",", "Rewind", "backward"), key("space", "Play", "playpause"), key(".", "Forward", "forward"), key("c", "Cycle", "repeat")],
            pair("shift+,", "shift+.", 0.08), Rail(.zoom), .off, [g(.z, undo, "undo"), g(.ell, ks("x"), "mixer")]),
        app("figma", "Figma", ["com.figma.Desktop"], .documented, "Tools and canvas zoom under one hand.",
            [key("v", "Move", "cursorarrow"), key("f", "Frame", "square.dashed"), key("shift+2", "Fit Selection", "arrow.up.left.and.down.right.magnifyingglass")],
            Rail(.undoRedo), Rail(.zoom), .off, [g(.circle, ks("o"), "ellipse"), g(.ell, ks("l"), "line")],
            note: "Tool keys only work when the canvas has focus, not while editing text."),
        app("photoshop", "Photoshop", ["com.adobe.Photoshop"], .documented, "Swap tools and size the brush.",
            [key("b", "Brush", "paintbrush.pointed"), key("v", "Move", "arrow.up.and.down.and.arrow.left.and.right"), key("h", "Hand", "hand.raised")],
            pair("[", "]", 0.06), Rail(.zoom), .off, [g(.z, undo, "undo"), g(.circle, ks("m"), "marquee"), g(.caret, ks("cmd+t"), "free transform")],
            note: "The left slider changes brush size."),
        app("premiere", "Premiere Pro", ["com.adobe.PremierePro"], .documented, "Shuttle, step and zoom the timeline.",
            [key("j", "Shuttle Back", "backward"), key("k", "Stop", "stop"), key("l", "Shuttle Forward", "forward")],
            pair("left", "right", 0.05), Rail(.zoom), .off, [g(.z, undo, "undo"), g(.ell, ks("shift+["), "earlier edit")],
            note: "Some versions add the year to the app identifier. Reassign the layout if it doesn’t become active."),
        app("aftereffects", "After Effects", ["com.adobe.AfterEffects"], .documented, "Preview, keyframes and composition zoom.",
            [key("j", "Previous Keyframe", "arrowtriangle.left"), key("space", "Preview", "play"), key("k", "Next Keyframe", "arrowtriangle.right")],
            pair("pageup", "pagedown", 0.05), Rail(.zoom), .off, [g(.z, undo, "undo"), g(.up, ks("u"), "show keyframes")],
            note: "The left slider steps single frames."),
        app("slack", "Slack", ["com.tinyspeck.slackmacgap"], .documented, "Switch, search and catch up. Nothing is ever sent.",
            [key("cmd+k", "Quick Switch", "arrow.left.arrow.right"), key("cmd+g", "Search", "magnifyingglass"), act("back"), act("forward")],
            Rail(.scroll), pair("opt+shift+down", "opt+shift+up"), .off, [g(.circle, ks("cmd+shift+a"), "all unreads")],
            note: "The right slider moves between unread conversations."),
        app("zoom", "Zoom", ["us.zoom.xos"], .documented, "Meeting controls with room to aim.",
            [key("cmd+shift+a", "Mute", "mic.slash"), key("cmd+shift+v", "Video", "video"), key("cmd+u", "Participants", "person.2"), key("cmd+shift+h", "Chat", "bubble.left")],
            Rail(.brightness), Rail(.volume), .off, [g(.ell, ks("cmd+shift+f"), "full screen")],
            note: "Mute and Video act immediately and can turn your microphone or camera on. Glide can’t see their current state, so check Zoom’s own indicator."),
        app("notion", "Notion", ["notion.id"], .documented, "Search, create and move around pages.",
            [act("back"), key("cmd+k", "Search", "magnifyingglass"), key("cmd+n", "New Page", "square.and.pencil"), key("cmd+\\", "Sidebar", "sidebar.left")],
            Rail(.scroll), Rail(.zoom), .off, [g(.up, .init("newTab"), "new tab"), g(.z, undo, "undo")]),
        app("word", "Word", ["com.microsoft.Word"], .documented, "Formatting and editing history.",
            [key("cmd+b", "Bold", "bold"), key("cmd+i", "Italic", "italic"), key("cmd+f", "Find", "magnifyingglass")],
            Rail(.scroll), Rail(.undoRedo), .off, [g(.z, undo, "undo"), g(.check, ks("cmd+opt+a"), "comment")],
            note: "Word has no zoom shortcut, so the sliders scroll and undo instead."),
        app("excel", "Excel", ["com.microsoft.Excel"], .documented, "Find, format and change sheets.",
            [key("cmd+f", "Find", "magnifyingglass"), key("cmd+1", "Format Cells", "tablecells"), key("cmd+shift+t", "AutoSum", "sum")],
            Rail(.scroll), Rail(.undoRedo), pair("opt+left", "opt+right"), [g(.z, undo, "undo")],
            note: "The bottom slider changes sheet."),
        app("powerpoint", "PowerPoint", ["com.microsoft.Powerpoint"], .documented, "Start, advance and leave a slide show.",
            [key("cmd+shift+return", "Start Show", "play.rectangle"), key("left", "Back", "chevron.left"), key("right", "Advance", "chevron.right"), key("escape", "Exit Show", "xmark.rectangle")],
            Rail(.brightness), Rail(.volume), .off, [g(.circle, ks("cmd+shift+n"), "new slide")],
            note: "Back and Advance change slides during a show. In the editor they move the selection."),
    ]

    public static let generals: [PadTemplate] = [
        general("media", "Media", "Transport on top, seek and volume at the sides.",
                [act("previousTrack"), act("playPause"), act("nextTrack")], Rail(.seek), Rail(.volume), .off, [g(.circle, .init("toggleMute"), "mute")],
                note: "Seeking works with Music and Spotify."),
        general("everyday", "Everyday", "Clipboard and undo, with light and sound close by.",
                [act("copy"), act("paste"), act("undo")], Rail(.brightness), Rail(.volume), .off, [g(.circle, .init("missionControl"), "Mission Control"), g(.check, .init("spotlight"), "Spotlight")]),
        general("windows", "Windows and Spaces", "See everything, then move between desktops.",
                [act("missionControl"), act("appWindows", "App Windows"), act("showDesktop", "Desktop")], Rail(.switchApps), Rail(.volume), Rail(.switchDesktops),
                [g(.down, .init("minimize"), "minimize"), g(.up, .init("fullScreen"), "full screen"), g(.z, .init("previousApp"), "previous app")]),
        general("browsing", "Browsing", "Works in any browser.",
                [act("back"), act("forward"), act("reload"), act("newTab"), act("closeTab")], Rail(.scroll), Rail(.zoom), Rail(.switchTabs), [g(.z, .init("reopenTab"), "reopen tab")]),
        general("writing", "Writing", "Clipboard and selection, with undo as a slider.",
                [act("cut"), act("copy"), act("paste"), act("selectAll")], Rail(.undoRedo), Rail(.scroll), .off, [g(.check, ks("cmd+s"), "save"), g(.circle, ks("cmd+f"), "find")]),
        general("reading", "Reading", "Page, find and enlarge.",
                [key("pageup", "Page Up", "arrow.up.doc"), key("cmd+f", "Find", "magnifyingglass"), key("pagedown", "Page Down", "arrow.down.doc")],
                Rail(.scroll), Rail(.zoom), Rail(.brightness), [g(.up, ks("home"), "start"), g(.down, ks("end"), "end")]),
        general("screenshots", "Screenshots", "Every kind of capture, one tap each.",
                [act("screenshotScreen", "Screen"), act("screenshotSelection", "Selection"), act("screenshotWindow", "Window"), act("screenshotToolbar", "Toolbar")],
                Rail(.brightness), Rail(.zoom), .off, [g(.circle, .init("showDesktop"), "show desktop")]),
        general("presenter", "Presenter", "Big targets for moving through slides.",
                [key("left", "Previous", "chevron.left"), key("escape", "Escape", "escape"), key("right", "Next", "chevron.right")], Rail(.brightness), Rail(.volume), .off,
                [g(.right, ks("right"), "next"), g(.left, ks("left"), "previous")]),
        general("video", "Video", "Watch in any player.",
                [key("space", "Play", "playpause"), act("toggleMute", "Mute"), act("fullScreen", "Full Screen")], pair("left", "right", 0.08), Rail(.volume), Rail(.brightness),
                [g(.caret, .init("fullScreen"), "full screen")], note: "Seeking sends the arrow keys, which most players use to skip a few seconds."),
        general("maccontrols", "Mac Controls", "The settings you reach for most.",
                [act("spotlight"), act("toggleMute", "Mute"), act("sleepDisplay", "Sleep Display")], Rail(.brightness), Rail(.volume), Rail(.keyboardLight),
                [g(.ell, .init("lockScreen"), "lock screen")], note: "Keyboard light needs a Mac with a backlit keyboard."),
        { var t = general("minimal", "Minimal", "One button and one slider. Everything else stays native.", [act("playPause")], .off, Rail(.volume), .off, [])
          var l = t.layout; l.drawEnabled = false
          t = PadTemplate(id: t.id, name: t.name, summary: t.summary, isApp: false, bundleIDs: [], evidence: t.evidence, note: nil, layout: l); return t }(),
    ]
}
