// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
// env: HYPERBOX_DEMO_STATE=send-slow
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. Undo on a reply's pill (SendStage, S3 and S4), with the real
// Undo button: the pill stays, Undo gives, the track fills again, the plane turns round and the
// seconds fade; the list row keeps its clock through the press (350 ms), then fades to the draft.
// After the press and the row's fade (470 ms) the box is back in its card under the
// shell, which carries the pill there on the shell spring (references at 0.9 and 1.1); it lands
// with the focus and the caret at the end of the text, the pill closed and the row's Draft back;
// on the way the reader never shows the draft as a line or a card.
// An Undo at the moment the send leaves (the pointer holds the pill until its last moment, and Z
// comes as it lets go) either brings the box back or lets the send go with the error in the
// slot, never both (the server takes each send slowly here).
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
    readonly property var outbox: JSON.parse(Composer.outboxJson)
    readonly property string subject: "Flight change for Friday"
    property Item sendShell: null
    property Item layerA: null
    property real thread: -1
    property real key: -1
    property real pressedAt: 0
    property real startedAt: 0
    // At the landing the late reference still ran; the early one has ended by the next step.
    property bool lateRan: false
    property real outboxId: -1
    // From the Undo to the row's Draft: whether the reader showed the draft as a line or a card.
    property bool watching: false
    property bool draftShown: false
    readonly property bool draftShows: compose.replyLine !== null || shell.messages.some(m => m.draft === true)
    onDraftShowsChanged: if (test.watching && test.draftShows) test.draftShown = true
    // The pill as Undo pressed it (the plane starts to turn): the unfold starts at once and closes
    // the pill, so a later step may find it gone.
    property var atPress: null
    Connections {
        target: test.toast.glyph
        function onMovingChanged() {
            if (test.watching && !test.atPress && test.toast.glyph.moving)
                test.atPress = { shown: test.toast.visible, track: test.toast.track.running || test.toast.track.fading }
        }
    }

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key_(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    function click(item) { events.mouseClick(item, item.width / 2, item.height / 2, Qt.LeftButton, Qt.NoModifier, -1) }
    function named(item, name) {
        for (const c of item.children) {
            if (c.objectName === name) return c
            const found = named(c, name)
            if (found) return found
        }
        return null
    }
    function threadOpen() { return shell.thread?.subject === test.subject && compose.message >= 0 }
    function record() { return sends.records.find(r => r.outbox === test.outboxId) ?? null }
    function shown(r) { return test.stage.plays[String(r.key)]?.shown || r.shown }
    function counting() {
        const r = sends.records[0]
        if (!r || r.outbox < 0 || test.shown(r) !== "pending" || !test.stage.idle) return false
        test.outboxId = r.outbox
        return true
    }
    function row() { return shell.listPane.listView.currentItem }
    function back() { return compose.replying && reply.editor.content().text.startsWith("Undo me.") && test.sends.records.length === 0 }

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
                test.layerA = test.named(test.stage, "sendLayerA")
                test.thread = shell.currentThread
                test.key_(Qt.Key_R)
            } },
            { what: "the reply box", until: () => compose.replying && reply.editor.activeFocus, then: () => {
                test.type("Undo me.")
                test.key_(Qt.Key_Return, Qt.ControlModifier)
            } },
            { what: "the pill counts down", until: () => test.counting() && test.toast.visible, then: () => {
                test.watching = true
                test.draftShown = test.draftShows
                test.pressedAt = Date.now()
                test.click(test.toast.actionItem)
            } },
            { what: "Undo presses the pill, which stays", until: () => test.stage.plays[String(test.record()?.key)]?.undoAt > 0,
              layout: false, then: () => {
                test.check(test.record().undoing === "toast", "taken back with the pill's Undo")
                test.check(test.atPress !== null, "the plane turns round")
                test.check(test.atPress?.shown, "the pill stays for the unfold")
                test.check(test.atPress?.track, "the time comes back")
            } },
            { what: "the box is back under the shell", until: () => test.stage.carried?.went === true, layout: false, then: () => {
                test.check(compose.replying && reply.editor.content().text.startsWith("Undo me."), "the composer has the text as sent")
                test.check(test.layerA.hideSource && test.layerA.sourceItem === reply, "only the shell shows the box until it lands")
                test.check(test.stage.reader.hold, "the reader waits for the unfold")
                test.check(!test.toast.visible, "the pill closed quietly; the shell carries it")
            } },
            { what: "it lands with the shell spring", until: () => test.stage.carried === null, then: () => {
                test.check(!early.running && test.lateRan, "the unfold lands between 0.9 and 1.1 of 670 ms")
                test.check(!test.layerA.hideSource, "the box shows")
                test.check(reply.editor.activeFocus && reply.editor.cursorPosition === reply.editor.length,
                           "the focus and the caret at the end of the text")
                test.check(!test.stage.reader.hold, "the reader's updates go on")
            } },
            { what: "the send's record goes, and the row shows its draft", until: () => test.sends.records.length === 0
                && test.row()?.status === "draft", then: () => {
                test.check(test.outbox.length === 0, "nothing waits in the Outbox")
                test.check(!test.draftShown, "no draft line or draft card while the box came back")
                test.watching = false
                test.key_(Qt.Key_Return, Qt.ControlModifier)
            } },
            // Undo at the moment the send leaves.
            { what: "it counts down again", until: () => test.counting() && test.toast.visible },
            { what: "its last moment", until: () => test.sends.leftMs(test.record()) < 120, timeout: 8000, layout: false, then: () => {
                const item = test.toast.contentItem
                const position = item.mapToItem(null, item.width / 2, item.height / 2)
                WheelInput.movePointer(position.x, position.y)
            } },
            // The hold reaches the engine in time, or the send has left.
            { what: "the pointer holds it", until: () => driver.waited >= 300, layout: false, then: () => {
                WheelInput.movePointer(5, 5)
                test.key_(Qt.Key_Z)
            } },
            // Undone (the box is back), or too late (the slot says the send went on).
            { what: "it settles", until: () => test.stage.idle && (test.back() || (test.toast.visible && test.toast.error)),
              timeout: 10000, then: () => {
                  const back = test.back()
                  const left = test.outbox.some(m => m.id === test.outboxId) || JSON.parse(Composer.outboxDoneJson).some(o => o.id === test.outboxId && o.how === "sent")
                  test.check(back !== left, "undone, or sent with the error; never both (back " + back + ", sent " + left + ")")
              } },
            { what: "the send ends", until: () => test.sends.records.length === 0, timeout: 10000, then: () => {
                if (compose.replying) reply.discardClicked()
            } },
            { what: "the toast closes", until: () => test.stage.idle, then: () => test.toast.close() },
            { what: "closed", until: () => !test.toast.visible },
        ]
    }
}
