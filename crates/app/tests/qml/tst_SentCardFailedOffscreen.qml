// env: HYPERBOX_DEMO_STATE=send-reject
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs, with the send's motions (SendStage). A reply counts down, and J
// opens another thread before it leaves; the server refuses it for good (send-reject). Its card is
// not on screen, so the failure comes as the error pill, "Gmail rejected “x”" with Open Outbox, and
// screen readers hear it. Back in the thread, the card says Not sent with its note.
Item {
    id: test
    readonly property bool busy: driver.busy
    readonly property int timeout: 60000

    readonly property var compose: shell.compose
    readonly property var sends: compose.sends
    readonly property var stack: shell.messageStack
    readonly property var reply: compose.replyEditor
    readonly property var toast: compose.toast
    readonly property string subject: "Flight change for Friday"

    property real thread: -1
    property string draftId
    property var heard: []

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    function record() { return sends.records.find(r => r.draftId === test.draftId) ?? null }

    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Connections {
        target: test.toast
        function onAnnounced(text) { test.heard = test.heard.concat([text]) }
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
                  check(!!compose.stage, "the send's motions are wired")
                  test.thread = shell.currentThread
                  composeFile.setValue("undoSend", 5)
                  key(Qt.Key_R)
              } },
            { what: "R opens the box", until: () => compose.replying && reply.editor.activeFocus,
              then: () => {
                  test.draftId = compose.replyState.draftId
                  type("Booked the car for 9.")
                  key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "it counts down", until: () => record()?.outbox >= 0 && record().shown === "pending" && toast.visible,
              then: () => key(Qt.Key_J) },
            { what: "away from its card, the refusal comes as the error pill",
              until: () => shell.currentThread !== test.thread && record()?.phase === "failed" && toast.visible && toast.action === "Open Outbox" && compose.stage.idle,
              then: () => {
                  check(toast.message.startsWith("Gmail rejected “"), "the pill says what happened, got " + toast.message)
                  check(test.heard.includes(toast.message), "screen readers hear it, heard " + JSON.stringify(test.heard))
                  check(stack.outgoingCards.length === 0, "no card in another thread")
                  key(Qt.Key_K)
              } },
            { what: "back in the thread, the card says Not sent with its note",
              until: () => shell.currentThread === test.thread && stack.outgoingCard(record()?.outbox ?? -1)?.noteItem?.opacity === 1 && compose.stage.idle,
              then: () => {
                  const card = stack.outgoingCard(record().outbox)
                  check(card.status === "failed" && card.edge === "failed", "Not sent with the failed light, got " + card.status + ", " + card.edge)
              } }
        ]
    }
}
