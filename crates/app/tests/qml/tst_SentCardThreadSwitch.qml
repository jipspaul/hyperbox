// env: HYPERBOX_DEMO_STATE=send-slow
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs, with the send's motions (SendStage). A reply counts down, and J
// opens another thread before it leaves: its launch goes to the pill, "Sending “x”", since its card
// is not on screen. K back while the server takes it (send-slow): the pill leaves and the card shows
// the reply at its phase, Sending with its light, and every motion has ended.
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

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    function record() { return sends.records.find(r => r.draftId === test.draftId) ?? null }

    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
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
            { what: "J: its launch goes to the pill", until: () => shell.currentThread !== test.thread && record()?.phase === "sending" && compose.stage.idle,
              then: () => {
                  check(record().presented === "pill", "the pill carries it, got " + record().presented)
                  check(toast.visible && toast.message.startsWith("Sending “"), "the pill says it sends, got " + toast.message)
                  check(stack.outgoingCards.length === 0, "no card in another thread")
                  key(Qt.Key_K)
              } },
            { what: "K: the card shows it at its phase, and every motion ends",
              until: () => shell.currentThread === test.thread && stack.outgoingCard(record()?.outbox ?? -1)?.visible && compose.stage.idle,
              then: () => {
                  const card = stack.outgoingCard(record().outbox)
                  check(record().phase === "sending", "it still sends, got " + record().phase)
                  check(card.status === "sending" && card.edge === "sending", "Sending with its light, got " + card.status + ", " + card.edge)
                  check(card.opacity === 1 && card.card.y === 0 && Object.keys(card.pinned).length === 0, "the card is at rest")
                  check(record().presented === "card", "the card shows it now, got " + record().presented)
                  check(!toast.visible || compose.toastOutbox !== record().outbox, "the pill left")
              } }
        ]
    }
}
