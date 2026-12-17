// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. The reply box folds into the pill (SendStage, S1). In the frame
// the box leaves, the shell shows what the box showed (its shell held at t = 0); the fold starts
// no sooner than 270 ms after Send and lands with the shell spring (670 ms, between references at
// 0.9 and 1.1 of it, on the wall clock of both threads); the answered card's slot goes at once and
// the page stays put; the reader waits for the fold; the pill counts down from the setting. A
// refused send never folds and keeps its text. Send and archive takes the thread away only once
// the pill shows, or as the pill comes in when the person went to another thread before the fold;
// taken back while it folds, it leaves the thread in the Inbox.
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
    property Item sendShell: null
    // The stage's own spring, while the test holds the shell still.
    property QtObject spring: null
    property var before: null
    property real thread: -1
    property real key: -1
    property real startedAt: 0
    property real pressedAt: 0
    // At the landing the late reference still ran; the early one has ended by the next step.
    property bool lateRan: false
    property int shells: 0
    property real contentY: 0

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
    // The first pixel that differs by more than 2/255 in a channel, away from the rounded corners
    // (the shell's 16 px against the card's 12 px).
    function differs(a, b) {
        if (!a || !b || a.width !== b.width || a.height !== b.height) return "the grabs differ in size"
        const corner = Math.ceil(17 * (test.Window.window?.devicePixelRatio ?? 1))
        for (let y = 1; y < a.height - 1; y += 2) {
            for (let x = 1; x < a.width - 1; x += 2) {
                if ((x < corner || x >= a.width - corner) && (y < corner || y >= a.height - corner)) continue
                const p = a.pixel(x, y), q = b.pixel(x, y)
                if (p.a === 0 && q.a === 0) continue
                const d = Math.max(Math.abs(p.r - q.r), Math.abs(p.g - q.g), Math.abs(p.b - q.b), Math.abs(p.a - q.a))
                if (d > 2.5 / 255) return "pixel " + x + "," + y + ": " + p + " against " + q
            }
        }
        return ""
    }
    function threadOpen() { return shell.thread?.subject === test.subject && compose.message >= 0 }
    function record() { return sends.recordFor(test.key) }
    function shown(r) { return test.stage.plays[String(r.key)]?.shown || r.shown }

    Item { id: probe }
    // The shell's spring held still, for its first frame: a spring this slow has not moved by the
    // time the test grabs it.
    Item {
        id: frozen
        property real response: 500
        property real damping: 0.9
        property int duration: 600000
        property var curve: Theme.spring.shell.curve
    }
    // The fold's references, started in the GUI step its shell starts.
    Item {
        id: marker
        OpacityAnimator { id: early; target: marker; from: 1; to: 0.5; duration: 0.9 * Theme.spring.shell.duration }
        OpacityAnimator { id: late; target: marker; from: 1; to: 0.5; duration: 1.1 * Theme.spring.shell.duration }
    }
    Connections {
        target: test.sendShell
        function onRunningChanged() {
            if (!test.sendShell.running) return
            test.startedAt = Date.now()
            test.lateRan = false
            early.restart()
            late.restart()
        }
        function onFinished() { test.lateRan = late.running }
        function onVisibleChanged() { if (test.sendShell.visible) test.shells++ }
    }

    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Item {
        width: 1280
        height: 800
        AppShell { id: shell; anchors.fill: parent }
    }

    Component.onCompleted: Theme.motionScale = 1

    StepDriver {
        id: driver
        timeout: 8000
        steps: [
            { what: "the demo thread opens", until: () => test.threadOpen() && test.stage !== null, then: () => {
                composeFile.setValue("undoSend", 5)
                test.sendShell = test.named(test.stage, "sendShell")
                test.check(test.sendShell !== null, "the stage has its shell")
                test.thread = shell.currentThread
                test.key_(Qt.Key_R)
            } },
            { what: "the reply box", until: () => compose.replying && reply.editor.activeFocus, then: () => test.type("Folded reply.") },
            // The box without its caret and ring: the still holds the box as the person left it.
            { what: "the draft is saved", until: () => reply.editor.content().text === "Folded reply." && driver.waited >= 1200,
              then: () => {
                  // No hover in the box: an inert box takes the pointer from what it hovers.
                  WheelInput.movePointer(5, 5)
                  test.forceActiveFocus()
              } },
            { what: "the box at rest", until: () => !reply.showFocus && driver.waited >= 300, then: () => {
                test.before = test.grab(test.slot())
                test.spring = test.sendShell.spring
                test.sendShell.spring = frozen
                test.key = compose.replyState.key
                test.contentY = test.pane.flickable.contentY
                test.pressedAt = Date.now()
                reply.send()
                test.check(test.record()?.shown === "submitting", "a send on its way to the Outbox")
                test.check(reply.inert, "the box takes no input while the send waits")
            } },
            { what: "the frame the box leaves", until: () => test.stage.carried?.went === true, layout: false, then: () => {
                const r = test.record()
                test.check(!compose.replying, "the composer let the composition go")
                test.check(test.stage.reader.hold, "the reader waits for the fold")
                test.check(!test.pane.following, "the page stays where it is")
                const diff = test.differs(test.before, test.grab(test.sendShell.from))
                test.check(diff === "", "the shell's first frame is the box: " + diff)
                test.sendShell.spring = test.spring
                test.stage.finish()
            } },
            { what: "the pill counts down", until: () => test.stage.idle && test.toast.visible && test.shown(test.record()) === "pending", then: () => {
                test.check(test.toast.sendRecord && test.toast.surfaceShown, "the pill shows its own surface")
                test.check(test.toast.countdownWindow === 5000 && test.toast.countdownLeft > 4000, "the pill counts the setting, got "
                           + test.toast.countdownWindow + " and " + test.toast.countdownLeft)
                test.check(test.toast.secondsLeft === 5, "the pill shows the setting's seconds, got " + test.toast.secondsLeft)
                test.check(!test.stage.reader.hold, "the reader's updates go on")
                test.check(!test.named(test.stage, "sendShell").visible, "no shell is left")
                test.key_(Qt.Key_Z)
            } },
            { what: "Undo gives the box back", until: () => test.stage.idle && compose.replying && test.sends.records.length === 0,
              timeout: 4000, then: () => {
                test.check(reply.editor.content().text.startsWith("Folded reply."), "its text, got " + reply.editor.content().text)
                test.pressedAt = Date.now()
                test.contentY = test.pane.flickable.contentY
                test.key = compose.replyState.key
                test.key_(Qt.Key_Return, Qt.ControlModifier)
            } },
            { what: "the fold goes", until: () => test.stage.carried?.went === true && test.sendShell.running, layout: false, then: () => {
                const card = shell.messageStack.cardOf(test.record().state.message)
                test.check(card && card.replySpace === 0, "the answered card's slot goes at once")
                test.check(test.pane.flickable.contentY <= test.contentY, "the page moves only with its end")
            } },
            { what: "it lands with the shell spring", until: () => test.stage.carried === null && test.shown(test.record()) === "pending",
              then: () => {
                  test.check(!early.running && test.lateRan, "the fold lands between 0.9 and 1.1 of 670 ms")
                  test.key_(Qt.Key_Z)
              } },
            { what: "the box is back again", until: () => test.stage.idle && compose.replying && test.sends.records.length === 0, then: () => {
                test.shells = 0
                // A send the engine refuses: a composition it cannot read.
                compose.send(Object.assign(compose.replyFields(), { recipients: "nobody" }), { checked: true })
                test.check(test.sends.records.length === 1, "it began")
            } },
            { what: "the refusal", until: () => test.sends.records.length === 0 && test.toast.visible && test.toast.error, then: () => {
                test.check(test.shells === 0 && test.stage.carried === null, "a refused send never folds")
                test.check(compose.replying && reply.editor.content().text.startsWith("Folded reply."), "the box keeps its text")
                test.check(!reply.inert, "the box takes input again")
                test.toast.close()
            } },
            { what: "Send and archive", until: () => !test.toast.visible && compose.replyEditor.canSendAndArchive, then: () => {
                test.key = compose.replyState.key
                reply.editor.forceActiveFocus()
                test.key_(Qt.Key_Return, Qt.ControlModifier | Qt.AltModifier)
            } },
            { what: "the thread stays while it folds", until: () => test.stage.carried?.went === true, layout: false, then: () => {
                test.check(shell.threads.rowOf(test.thread) >= 0, "the thread is still in the list")
                test.check(!test.record().archived, "no archive yet")
            } },
            { what: "the thread goes once the pill shows", until: () => shell.threads.rowOf(test.thread) < 0, then: () => {
                test.check(test.toast.visible && test.toast.sendRecord, "the pill shows")
                test.check(test.record()?.archived === true, "archived")
                test.key_(Qt.Key_Z)
            } },
            { what: "Undo brings the thread and its reply back", until: () => compose.replying && test.sends.records.length === 0
                && shell.currentThread === test.thread, then: () => {
                test.check(reply.editor.content().text.startsWith("Folded reply."), "the reply's text")
                test.key = compose.replyState.key
                reply.editor.forceActiveFocus()
                test.key_(Qt.Key_Return, Qt.ControlModifier | Qt.AltModifier)
            } },
            // Taken back while it folds: the thread stays in the Inbox.
            { what: "Z while it folds", until: () => test.stage.carried?.went === true && test.sendShell.running, layout: false,
              then: () => test.key_(Qt.Key_Z) },
            { what: "the box is back, and its thread stayed", timeout: 6000,
              until: () => test.stage.idle && test.sends.records.length === 0 && (compose.replying || compose.sheet.visible), then: () => {
                  test.check(shell.threads.rowOf(test.thread) >= 0, "the thread is still in the Inbox")
                  test.check(compose.replying && shell.currentThread === test.thread, "the reply is back in its thread")
                  test.key = compose.replyState.key
                  reply.editor.forceActiveFocus()
                  test.key_(Qt.Key_Return, Qt.ControlModifier | Qt.AltModifier)
                  // Away before it folds: its pill comes in by itself.
                  test.key_(Qt.Key_J)
              } },
            { what: "the thread goes as the pill comes in", timeout: 6000, until: () => shell.threads.rowOf(test.thread) < 0 && test.toast.visible,
              then: () => {
                  test.check(test.record()?.archived === true, "archived")
                  test.key_(Qt.Key_Z)
              } },
            { what: "Undo brings it back once more", until: () => compose.replying && test.sends.records.length === 0
                && shell.currentThread === test.thread, then: () => {
                test.check(reply.editor.content().text.startsWith("Folded reply."), "the reply's text")
                reply.discardClicked()
            } },
            { what: "the toast closes", until: () => test.stage.idle, then: () => test.toast.close() },
            { what: "closed", until: () => !test.toast.visible },
        ]
    }
}
