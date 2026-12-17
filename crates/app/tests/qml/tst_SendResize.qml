// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
// env: HYPERBOX_CAPTURE_SCALE=1.6
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs, at a desktop scale of 1.6. In a compact shell's reader page,
// the shell's first frame is the reply box to 2/255, on device pixels (the shell sits in the part
// of the window that the offscreen screen draws at this scale). A fold that the window cuts short
// ends where it would have ended: ten
// resizes across width-medium down to 380 px, a hidden window and the quit question each leave
// the pill in its slot, no shell, no hold on the reader or the list, and the stills let their
// items go; the quit question shows over nothing of the stage.
Item {
    id: test
    readonly property bool busy: driver.busy
    // The host's own limit: the steps wait for several sends.
    readonly property int timeout: 40000

    readonly property var compose: shell.compose
    readonly property var stage: compose.stage
    readonly property var sends: compose.sends
    readonly property var reply: compose.replyEditor
    readonly property var toast: compose.toast
    readonly property var pane: shell.readerPane
    readonly property string subject: "Flight change for Friday"
    readonly property var widths: [1100, 892, 891, 700, 520, 380, 600, 891, 1000, 1280]
    property Item sendShell: null
    // The stage's own spring, while the test holds the shell still.
    property QtObject spring: null
    property Item stillA: null
    property var before: null
    property int resized: 0

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    TestResult { id: shots }
    function key_(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    function named(item, name) {
        for (const c of item.children) {
            if (c.objectName === name) return c
            const found = named(c, name)
            if (found) return found
        }
        return null
    }
    function rectOf(item) {
        const at = item.mapToItem(null, 0, 0)
        return Qt.rect(at.x, at.y, item.width, item.height)
    }
    // The part of the box the reader shows, in the window, grown as the stage grows its stills.
    function slot() {
        const box = rectOf(reply), view = rectOf(pane.flickable)
        const y = Math.max(box.y, view.y), bottom = Math.min(box.y + box.height, view.y + view.height)
        return test.stage.onPixels(Qt.rect(box.x, y, box.width, bottom - y))
    }
    function grab(rect) {
        probe.x = rect.x
        probe.y = rect.y
        probe.width = rect.width
        probe.height = rect.height
        return shots.grabImage(probe)
    }
    // The first pixel of `a` that no pixel of `b` matches to 2/255 at most one device pixel away,
    // away from the rounded corners (the shell's 16 px against the card's 12 px). In a still at a
    // fractional scale, Qt places a glyph up to a device pixel from where the window draws it;
    // lines and surfaces sit on the same pixels.
    function differs(a, b) {
        if (!a || !b || a.width !== b.width || a.height !== b.height) return "the grabs differ in size"
        const corner = Math.ceil(17 * (test.Window.window?.devicePixelRatio ?? 1))
        const near = (p, q) => Math.max(Math.abs(p.r - q.r), Math.abs(p.g - q.g), Math.abs(p.b - q.b), Math.abs(p.a - q.a)) <= 2.5 / 255
        for (let y = 2; y < a.height - 2; y += 2) {
            for (let x = 2; x < a.width - 2; x += 2) {
                if ((x < corner || x >= a.width - corner) && (y < corner || y >= a.height - corner)) continue
                const p = a.pixel(x, y)
                if (near(p, b.pixel(x, y))) continue
                let matched = false
                for (let dy = -1; dy <= 1 && !matched; dy++)
                    for (let dx = -1; dx <= 1 && !matched; dx++)
                        matched = near(p, b.pixel(x + dx, y + dy))
                if (!matched) return "pixel " + x + "," + y + ": " + p
            }
        }
        return ""
    }
    function threadOpen() { return shell.thread?.subject === test.subject && compose.message >= 0 }
    function shown(r) { return test.stage.plays[String(r.key)]?.shown || r.shown }
    // The pill counts down in its slot, and nothing of the stage is left.
    function rested() {
        const r = sends.records[0]
        return !!r && test.shown(r) === "pending" && test.stage.idle && test.toast.visible && test.toast.sendRecord
            && test.toast.surfaceShown && !test.sendShell.visible
    }
    function endState(what) {
        test.check(!test.stage.reader.hold, what + ": the reader's updates go on")
        test.check(!test.stage.inboxHeld, what + ": the list's updates go on")
        test.check(!compose.replying, what + ": the box let the reply go")
    }
    // Undo, then Send again from the box that came back.
    function again() {
        test.key_(Qt.Key_Z)
    }

    Item { id: probe }
    Item {
        id: frozen
        property real response: 500
        property real damping: 0.9
        property int duration: 600000
        property var curve: Theme.spring.shell.curve
    }
    QtObject {
        id: fakeWindow
        signal closing(var close)
        function close() {}
    }
    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    // Compact first, then the whole window, whose size the resizes change.
    property bool compactFirst: true
    Item {
        width: test.compactFirst ? 760 : test.width
        height: test.compactFirst ? 600 : test.height
        AppShell { id: shell; anchors.fill: parent }
    }
    Component.onCompleted: {
        Theme.motionScale = 1
        shell.compose.window = fakeWindow
    }

    StepDriver {
        id: driver
        timeout: 8000
        steps: [
            { what: "a compact window", until: () => shell.compact && test.threadOpen() && test.stage !== null, then: () => {
                composeFile.setValue("undoSend", 30)
                test.sendShell = test.named(test.stage, "sendShell")
                test.stillA = test.named(test.stage, "sendStillA")
                shell.page = 2
            } },
            { what: "its reader page", until: () => test.stage.readerShows && test.pane.visible, then: () => test.key_(Qt.Key_R) },
            { what: "the reply box", until: () => compose.replying && reply.editor.activeFocus, then: () => test.type("Resized reply.") },
            { what: "the draft is saved", until: () => reply.editor.content().text === "Resized reply." && driver.waited >= 1200,
              then: () => {
                  // No hover in the box: an inert box takes the pointer from what it hovers.
                  WheelInput.movePointer(5, 5)
                  test.forceActiveFocus()
              } },
            { what: "the box at rest", until: () => !reply.showFocus && driver.waited >= 300, then: () => {
                test.before = test.grab(test.slot())
                test.spring = test.sendShell.spring
                test.sendShell.spring = frozen
                reply.send()
            } },
            { what: "the frame the box leaves, on device pixels", until: () => test.stage.carried?.went === true, layout: false, then: () => {
                test.check(test.stillA.textureSize.width === Math.round(test.sendShell.from.width * 1.6), "the still holds device pixels")
                const diff = test.differs(test.before, test.grab(test.sendShell.from))
                test.check(diff === "", "the shell's first frame is the box at 1.6: " + diff)
                test.sendShell.spring = test.spring
                test.stage.finish()
            } },
            { what: "the pill", until: () => test.rested(), then: () => test.again() },
            { what: "the box is back", until: () => test.stage.idle && compose.replying && test.sends.records.length === 0,
              then: () => test.compactFirst = false },
            { what: "a wide window", until: () => !shell.compact && compose.replying, then: () => {
                reply.editor.forceActiveFocus()
                test.key_(Qt.Key_Return, Qt.ControlModifier)
            } },
            // Ten resizes during a fold.
            { what: "a fold to cut short", until: () => test.stage.carried?.went === true, layout: false, then: () => {
                test.resized = 0
                test.Window.window.width = test.widths[test.resized++]
            } },
            // The window takes its new size a moment later; the fold ends with it, long before it
            // would have landed.
            { what: "the first resize ends the fold", until: () => test.stage.carried === null && test.stage.idle,
              timeout: 300, layout: false },
        ].concat(Array.from({ length: 9 }, (_, i) => ({
            what: "resize " + (i + 2), layout: false, until: () => driver.waited >= 40,
            then: () => { test.Window.window.width = test.widths[test.resized++] }
        }))).concat([
            { what: "the resizes end the fold where it would have ended", until: () => test.rested(), then: () => {
                test.endState("resized")
                test.check(test.Window.window.width === 1280, "the last width")
            } },
            { what: "the stills let their items go", until: () => test.stillA.sourceItem === null, then: () => test.again() },
            { what: "the box is back once more", until: () => test.stage.idle && compose.replying && test.sends.records.length === 0
                && test.threadOpen(), then: () => test.key_(Qt.Key_Return, Qt.ControlModifier) },
            // The window hides during a fold. A hidden window ends it in the same step; the window
            // shows again in it (its timers wait while it hides).
            { what: "a fold to hide", until: () => test.stage.carried?.went === true, layout: false, then: () => {
                test.Window.window.visible = false
                // The stage is idle once the sync that the landing asked for has run.
                test.check(test.stage.carried === null, "the hidden window ended the fold")
                test.check(!test.sendShell.visible, "no shell is left")
                test.check(test.toast.visible && test.toast.surfaceShown, "the pill is in its place")
                test.endState("hidden")
                test.Window.window.visible = true
            } },
            { what: "the window shows the pill", until: () => test.Window.window.visible && test.rested(), then: () => test.again() },
            { what: "the box is back for the quit question", until: () => test.stage.idle && compose.replying && test.sends.records.length === 0,
              then: () => test.key_(Qt.Key_Return, Qt.ControlModifier) },
            // The quit question opens during a fold.
            { what: "a fold under the quit question", until: () => test.stage.carried?.went === true, layout: false, then: () => {
                test.check(!compose.mayQuit(), "the send waits: Hyperbox asks")
                test.check(test.stage.carried === null, "the question ends the fold at once")
            } },
            { what: "the question ends the fold", until: () => compose.quitDialog.opened && test.stage.idle, then: () => {
                test.check(!test.sendShell.visible, "no shell over the question")
                test.check(test.toast.visible && test.toast.held, "the pill holds while the question waits")
                test.endState("asked")
                compose.quitDialog.reject()
            } },
            { what: "the pill counts on", until: () => !compose.quitDialog.visible && test.rested() && !test.toast.held, then: () => test.again() },
            { what: "the box is back at the end", until: () => test.stage.idle && compose.replying && test.sends.records.length === 0,
              then: () => reply.discardClicked() },
            { what: "the toast closes", until: () => !compose.replying, then: () => test.toast.close() },
            { what: "closed", until: () => !test.toast.visible },
        ])
    }
}
