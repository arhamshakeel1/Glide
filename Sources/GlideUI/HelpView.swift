import MacCapture
import SwiftUI

struct HelpTopic: Identifiable, Hashable { let id: String, title: String, body: [String] }
enum HelpContent {
    static func row(_ key: String) -> String { "Hold \(key), slide across the top row, then lift to choose. Slide out of the row to cancel." }
    static func topics(_ key: String) -> [HelpTopic] { let pane = Permission.wording().pane
        return [
        HelpTopic(id: "start", title: "Getting Started", body: ["Hold \(key). The pad’s edges become controls until you let go.", "Slide a finger along the right edge for volume and the left edge for brightness. The sides run all the way from bottom to top. While holding the key, tap or press the top row for previous, play and next.", "Not sure where a button is? \(row(key)) Resting too long also cancels.", "Draw a circle in the middle for Mission Control. Lift between gestures, and keep the key held as long as you like.", "Two fingers always belong to macOS, so scrolling, zooming and swiping between desktops keep working."]),
        HelpTopic(id: "layouts", title: "Layouts for Your Apps", body: ["The Everything layout is used wherever an app has no layout of its own.", "Add one with the plus button in Layouts, or start from a template. Glide switches when you change apps.", "To hold on to one layout for a while, choose it under Layouts in the menu bar. Automatic switches back."]),
        HelpTopic(id: "shapes", title: "Teaching Shapes", body: ["Choose Teach a Shape in Shapes and draw it three times in one stroke.", "If Glide often misses a shape, edit it and add more examples. If it warns about a similar shape, change one of them.", "Direction counts. An upward swipe and a downward swipe are different shapes."]),
        HelpTopic(id: "free", title: "Without the Key", body: ["The left, right and bottom edges work without the key unless you change that in Activation. Start at the very edge and slide along it.", "It ignores resting, two fingers, inward movement, and anything within a moment of typing. If it still gets in the way, turn that edge off, or choose Pause.", "Buttons, shapes, corners and everything that edits or switches always need the key."]),
        HelpTopic(id: "media", title: "Media and Corners", body: ["Choose Media Strip for an edge, best the bottom one. Tap its left, middle or right third for previous, play or pause, and next. The middle needs two taps unless you change that.", "Sliding skips through the video in front, or changes track if you prefer. On YouTube the whole edge is the whole video, if you allow Glide to use its length in Edges. Elsewhere it moves in the player’s own steps.", "Tap the volume edge twice to mute, and twice again for sound. You don’t need the key, but start at the very edge. With Tap to click, the first tap still clicks where the pointer is. The edge’s Options have switches for both.", "Corners are in Edges. Tap one twice while holding the key."]),
        HelpTopic(id: "feel", title: "Pointer and Feel", body: ["The pointer moves with your finger while you slide. Holding it still would mean disconnecting it for the whole Mac and moving it back again and again. If Glide stopped at the wrong moment, you could be left without a pointer. So Glide doesn’t do it.", "Haptic Feedback starts at Medium. Change it in Feedback, or under the three dots in the menu panel. macOS has no strength setting, so the levels differ in how many taps you get.", "The top edge can be one slider instead of buttons. Choose that in Edges, under Top edge. Your buttons are kept."]),
        HelpTopic(id: "video", title: "Skipping in a Video", body: ["In Edges, open an edge’s Options and choose Skip Through Video. It is off until you choose it.", "It works in Apple TV, IINA and VLC with their own skip keys. How far each step goes is up to the player.", "Browsers are off until you allow them in Edges. Click the video first. Before every key Glide checks that a player it knows, such as YouTube’s, is focused. If it can’t tell, it sends nothing. The reason is in the menu panel, never on top of your screen."]),
        HelpTopic(id: "trouble", title: "Troubleshooting", body: ["Nothing happens: check the menu bar. If it says Permission needed, open Privacy & About and follow the steps for \(pane).", "Changing the permission: quit Glide first, every time. Removing it while Glide is running can freeze input. Then change the list and open Glide again.", "Permission looks granted but Glide says otherwise: quit Glide, remove it from the list, add it again, then open it. macOS may forget the permission when the app is replaced.", "Glide says Stopped: it lost its permission or macOS turned its event filter off. It stays off until you choose Resume.", "Brightness is unavailable: the pointer is on a display that doesn’t accept brightness changes from the Mac.", "Typing while holding the key turns the pad off for that hold. Let go and hold again.", "The trackpad feels wrong: choose Pause in the menu bar. Everything returns to normal at once. Quitting does the same."]),
        HelpTopic(id: "stop", title: "Pausing and Removing", body: ["Pause from the menu bar stops all capture until you resume.", "To remove Glide, turn off Open at login, quit, move the app to the Trash, and remove it from \(pane)."]),
    ] }
}
struct HelpView: View {
    @State var selection: String?
    let key: String
    var body: some View {
        NavigationSplitView {
            List(HelpContent.topics(key), selection: $selection) { Text($0.title).tag($0.id) }.navigationSplitViewColumnWidth(220)
        } detail: {
            if let t = HelpContent.topics(key).first(where: { $0.id == selection }) {
                ScrollView { VStack(alignment: .leading, spacing: 10) { Text(t.title).font(.title3.weight(.semibold)); ForEach(t.body, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) } }.frame(maxWidth: 460, alignment: .leading).padding(20).frame(maxWidth: .infinity, alignment: .topLeading) }
            }
        }.frame(minWidth: 600, minHeight: 380)
    }
}
extension Notification.Name { static let glideShowOnboarding = Notification.Name("glide.onboarding"), glideShowHelp = Notification.Name("glide.help") }
