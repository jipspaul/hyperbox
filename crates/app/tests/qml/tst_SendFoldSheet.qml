// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
// env: HYPERBOX_DEMO_STATE=send-slow
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. A new message in a compact window: the sheet folds into the pill
// over the list (SendStage, S1). In the frame it goes, the sheet leaves with no motion of its own
// and the stage's scrim takes its dim, which fades on the smooth spring while the shell carries
// the form from its rect to the pill on the shell spring (references at 0.9 and 1.1 of each, on
// the wall clock of both threads). Undo opens the pill back into the sheet (S3, S4): the composer
// has it back after the press and the row's fade (470 ms), the sheet's own dim comes as the shell
// lands at its full strength in the frame the stage's goes, and the body has the focus with the
// caret at its end. With Undo send off it folds into "Sending", with no Undo and no countdown
// (S1a). Send later, which no pill carries, closes the sheet with its own exit motion.
Item {
    id: test
    readonly property bool busy: driver.busy
    // The host's own limit: the steps wait for several sends.
    readonly property int timeout: 40000

    readonly property var compose: shell.compose
    readonly property var stage: compose.stage
    readonly property var sends: compose.sends
    readonly property var sheet: compose.sheet
    readonly property var toast: compose.toast
    property Item sendShell: null
    property Item scrim: null
    property real key: -1
    property string draft
    property rect form
    property real pressedAt: 0
    property real startedAt: 0
    // At the landing the late reference still ran; the early one has ended by the next step.
    property bool lateRan: false
    // The sheet's own dim in the first frame after an unfold lands (the stage's scrim is gone
    // then), -1 for none.
    property real dimAtLanding: -2
    property bool unfoldLanded: false
    property bool undoing: false
    // The pill as Undo pressed it (the plane starts to turn): the unfold starts at once and closes
    // the pill, so a later step may find it gone.
    property var atPress: null
    Connections {
        target: test.toast.glyph
        function onMovingChanged() {
            if (test.undoing && !test.atPress && test.toast.glyph.moving)
                test.atPress = { shown: test.toast.visible, track: test.toast.track.running || test.toast.track.fading }
        }
    }
    Connections {
        target: test.stage
        function onCarriedChanged() { if (test.stage.carried === null && test.sheet.visible) test.unfoldLanded = true }
    }
    Connections {
        target: test.Window.window
        enabled: test.unfoldLanded
        function onFrameSwapped() {
            test.unfoldLanded = false
            const dimmer = test.stage.parent.children.find(c => c.instant !== undefined && c.visible) ?? null
            test.dimAtLanding = dimmer ? dimmer.opacity : -1
        }
    }
    // When a Send later's sheet let its composition go, and when it closed.
    property real leftAt: 0
    property real closedAt: 0
    Connections {
        target: test.compose
        function onSheetStateChanged() { if (test.compose.sheetState === null) test.leftAt = Date.now() }
    }
    Connections {
        target: test.sheet
        function onClosed() { test.closedAt = Date.now() }
    }

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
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
    function near(a, b) { return Math.abs(a.x - b.x) < 1 && Math.abs(a.y - b.y) < 1 && Math.abs(a.width - b.width) < 1 && Math.abs(a.height - b.height) < 1 }
    function record() { return sends.records.find(r => r.state.draftId === test.draft) ?? null }
    function shown(r) { return test.stage.plays[String(r.key)]?.shown || r.shown }

    // The steps' references, started in the GUI step the shell starts.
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
        width: 640
        height: 800
        AppShell { id: shell; anchors.fill: parent }
    }

    Component.onCompleted: Theme.motionScale = 1

    StepDriver {
        id: driver
        timeout: 8000
        steps: [
            { what: "a compact window", until: () => shell.compact && compose.accounts.length > 0 && test.stage !== null, then: () => {
                composeFile.setValue("undoSend", 5)
                test.sendShell = test.named(test.stage, "sendShell")
                test.scrim = test.named(test.stage, "sendScrim")
                compose.newMessageTo("lina@example.com")
            } },
            { what: "the sheet", until: () => sheet.opened, then: () => {
                sheet.subject = "Folded sheet"
                sheet.bodyEditor.forceActiveFocus()
                test.type("From the sheet.")
            } },
            { what: "the text is in", until: () => sheet.bodyEditor.length > 0 && driver.waited >= 300, then: () => {
                test.draft = compose.sheetState.draftId
                test.form = test.rectOf(sheet.contentItem)
                test.pressedAt = Date.now()
                test.key_(Qt.Key_Return, Qt.ControlModifier)
                test.check(sheet.inert, "the sheet takes no input while the send waits")
            } },
            { what: "the sheet goes, and its dim with the shell", until: () => test.stage.carried?.went === true && test.sendShell.running,
              layout: false, then: () => {
                test.check(!sheet.visible, "the sheet left with no motion of its own")
                test.check(test.scrim.visible, "the stage's scrim takes the sheet's dim")
                test.check(test.near(test.sendShell.from, test.form), "the shell starts at the form, got " + test.sendShell.from + " for " + test.form)
                test.check(test.sendShell.outgoingPlace === "scaleWidth" && test.sendShell.incomingPlace === "center",
                           "the form scales with the shell's width; the pill's content is centered")
            } },
            { what: "it lands with the shell spring", until: () => test.stage.carried === null && test.shown(test.record()) === "pending",
              then: () => {
                  test.check(!early.running && test.lateRan, "the fold lands between 0.9 and 1.1 of 670 ms")
                  test.check(!test.scrim.visible, "the scrim is gone")
                  test.check(test.toast.visible && test.toast.sendRecord && test.toast.surfaceShown, "the pill shows")
                  test.check(test.toast.parent === shell.listPane, "the pill sits over the compact list")
                  test.check(test.toast.action === "Undo" && test.toast.countdownWindow === 5000, "the pill counts down with Undo")
                  test.pressedAt = Date.now()
                  test.undoing = true
                  test.key_(Qt.Key_Z)
              } },
            { what: "Undo presses the pill", until: () => test.stage.plays[String(test.record()?.key)]?.undoAt > 0, then: () => {
                test.check(test.atPress !== null, "the plane turns round")
                test.check(test.atPress?.track, "the track rewinds")
            } },
            { what: "the pill opens back into the sheet", until: () => test.stage.carried?.went === true, layout: false, then: () => {
                test.check(sheet.visible && !sheet.dim, "the sheet is there, under the shell, with no dim of its own")
                test.check(test.scrim.visible, "the stage's scrim comes")
                test.check(test.sendShell.incomingPlace === "scaleWidth" && test.sendShell.outgoingPlace === "center",
                           "the form comes in scaled with the shell's width")
            } },
            { what: "the sheet is back", until: () => test.stage.idle && test.sends.records.length === 0, then: () => {
                test.check(!early.running && test.lateRan, "the unfold lands between 0.9 and 1.1 of 670 ms")
                test.check(sheet.opened && sheet.dim && !test.scrim.visible, "the sheet's own dim took over")
                test.check(test.dimAtLanding === 1, "at its full strength in the landing's frame, got " + test.dimAtLanding)
                test.check(!test.toast.visible, "the pill closed")
                test.check(sheet.bodyEditor.activeFocus && sheet.bodyEditor.cursorPosition === sheet.bodyEditor.length,
                           "the focus and the caret at the end of the text")
                test.check(sheet.bodyEditor.getText(0, sheet.bodyEditor.length).startsWith("From the sheet."), "the text as sent")
                composeFile.setValue("undoSend", 0)
                test.draft = compose.sheetState.draftId
                test.key_(Qt.Key_Return, Qt.ControlModifier)
            } },
            { what: "with Undo send off, it folds into Sending", until: () => test.stage.carried?.went === true, layout: false },
            { what: "the pill says it is on its way", until: () => test.stage.carried === null, then: () => {
                const r = test.record()
                test.check(test.toast.visible && test.toast.message.startsWith("Sending “Folded sheet”"), "Sending, got " + test.toast.message)
                test.check(test.toast.action === "" && !test.toast.counting, "no Undo and no countdown")
                if (r) test.check(["launched", "sending", "delivered"].includes(test.shown(r)), "on its way, got " + test.shown(r))
            } },
            { what: "it leaves", until: () => test.sends.records.length === 0 && test.stage.idle, then: () => {
                composeFile.setValue("undoSend", 10)
                test.toast.close()
            } },
            { what: "closed", until: () => !test.toast.visible, then: () => compose.newMessageTo("lina@example.com") },
            { what: "a sheet for later", until: () => sheet.opened, then: () => {
                sheet.subject = "Sheet for later"
                sheet.bodyEditor.forceActiveFocus()
                test.type("Tomorrow.")
                test.closedAt = 0
                test.leftAt = 0
                compose.send(compose.sheetFields(), { at: new Date(Date.now() + 24 * 3600 * 1000), via: "button" })
            } },
            { what: "it closes with its exit motion", until: () => test.closedAt > 0 && test.leftAt > 0 && test.toast.visible, then: () => {
                test.check(test.closedAt - test.leftAt >= 60, "the sheet fades out, got " + (test.closedAt - test.leftAt) + " ms")
                test.toast.close()
            } },
            { what: "nothing is left", until: () => !test.toast.visible },
        ]
    }
}
