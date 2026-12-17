// env: HYPERBOX_DEMO_STATE=send-copy
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. A reply typed long enough for Hyperbox to keep its draft on the
// server has a mirror there, and the next sync brings that mirror into the thread (send-copy).
// After Send, the composer lets the reply go, but its mirror stays on the server until the
// message has left: no frame through the countdown and the sending shows it as a Draft card or
// its Edit draft. Undo brings the reply back into its box: no frame from the Undo to the caret
// shows the mirror either.
Item {
    id: test
    readonly property bool busy: driver.busy
    readonly property int timeout: 80000

    readonly property var compose: shell.compose
    readonly property var sends: compose.sends
    readonly property var stack: shell.messageStack
    readonly property var reply: compose.replyEditor
    readonly property var toast: compose.toast
    readonly property string subject: "Flight change for Friday"

    property string draftId
    property bool sampling: false
    property int frames: 0
    property int shown: 0
    property string seen
    property real mark: 0

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    // The newest send: the first reply's record stays while its card shows.
    function record() { return sends.records[sends.records.length - 1] ?? null }
    function mirror() { return shell.allMessages.find(m => m.draft && m.draft_key === test.draftId) ?? null }
    // A draft card on screen, or its Edit draft: what the mirror would show as.
    function draftShown() {
        if (shell.messages.some(m => m.draft)) return "a draft in the reader's messages"
        for (const c of stack.liveCards)
            if (c.draft && c.visible) return "a Draft card"
        return ""
    }

    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Connections {
        target: test.Window.window
        function onFrameSwapped() {
            if (!test.sampling) return
            test.frames++
            const what = test.draftShown()
            if (what) {
                test.shown++
                test.seen = what
            }
        }
    }
    Item {
        width: 1280
        height: 800
        AppShell { id: shell; anchors.fill: parent }
    }

    StepDriver {
        id: driver
        timeout: 15000
        steps: [
            { what: "the demo thread opens", until: () => shell.thread?.subject === test.subject && shell.messages.length === 3 && stack.newestCard?.pageReady,
              then: () => {
                  composeFile.setValue("undoSend", 5)
                  key(Qt.Key_R)
              } },
            { what: "R opens the box", until: () => compose.replying && reply.editor.activeFocus,
              then: () => {
                  test.draftId = compose.replyState.draftId
                  type("Booked the car for 9.")
                  test.mark = Date.now()
              } },
            // Three quiet seconds after the last edit, the draft goes to the server.
            { what: "the draft is kept on the server", until: () => Date.now() - test.mark > 4500,
              then: () => MailService.retry() },
            { what: "the sync brings its mirror, which the box covers", until: () => mirror() !== null,
              then: () => {
                  check(test.draftShown() === "", "the box covers its mirror: " + test.draftShown())
                  test.sampling = true
                  key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "the countdown, the sending and the Sent message", until: () => record()?.shown === "delivered",
              then: () => {
                  test.sampling = false
                  check(test.frames > 0, "frames were drawn")
                  check(test.shown === 0, test.shown + " frames of " + test.frames + " showed the mirror: " + test.seen)
                  key(Qt.Key_R)
              } },
            { what: "R opens a new box", until: () => compose.replying && reply.editor.activeFocus,
              then: () => {
                  test.draftId = compose.replyState.draftId
                  type("Or at 10?")
                  test.mark = Date.now()
              } },
            { what: "its draft is kept on the server", until: () => Date.now() - test.mark > 4500,
              then: () => MailService.retry() },
            { what: "the sync brings its mirror", until: () => mirror() !== null,
              then: () => key(Qt.Key_Return, Qt.ControlModifier) },
            { what: "it counts down", until: () => record()?.outbox >= 0 && toast.visible && toast.countdown,
              then: () => {
                  test.frames = 0
                  test.shown = 0
                  test.sampling = true
                  key(Qt.Key_Z)
              } },
            { what: "Undo gives the reply back, with the caret",
              until: () => compose.replying && reply.editor.activeFocus && !sends.records.some(r => r.draftId === test.draftId),
              then: () => {
                  test.sampling = false
                  check(test.frames > 0, "frames were drawn")
                  check(test.shown === 0, test.shown + " frames of " + test.frames + " showed the mirror: " + test.seen)
                  check(reply.editor.content().text === "Or at 10?", "the text is back, got " + reply.editor.content().text)
                  check(mirror() !== null && test.draftShown() === "", "the box covers its mirror again")
              } }
        ]
    }
}
