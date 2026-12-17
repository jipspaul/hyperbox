// env: HYPERBOX_DEMO_STATE=send-slow
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. A reply with a file takes 3 s at the server (send-slow). J and K
// while it is sending: back in the thread, its card shows it at once at its phase, Sending with
// the light and its page, and its file shown only; the thread's JSON never holds its pending id.
// A reply taken back before it left (Undo in its countdown) has no card: J and K show none.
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
    readonly property url file: Qt.resolvedUrl("../../../demo/files/redlines.txt")

    property real thread: -1
    property real outbox: -1
    property string draftId

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    function card() { return stack.outgoingCard(test.outbox) }
    function threadShown() { return shell.currentThread === test.thread && shell.thread !== null && stack.newestCard !== null }
    function noPendingIds() { return shell.allMessages.every(m => m.id >= 0) }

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
                  test.thread = shell.currentThread
                  composeFile.setValue("undoSend", 0)
                  key(Qt.Key_R)
              } },
            { what: "R opens the box", until: () => compose.replying && reply.editor.activeFocus,
              then: () => {
                  type("The redlines are attached.")
                  compose.addFiles(compose.replyState.draftId, [test.file])
              } },
            { what: "its file is stored", until: () => (compose.replyState?.attachments ?? []).length === 1 && compose.fileStatus(compose.replyState) === "",
              then: () => key(Qt.Key_Return, Qt.ControlModifier) },
            { what: "it sends, in its card", until: () => sends.records[0]?.phase === "sending" && sends.records[0].outbox >= 0
                  && stack.outgoingCards[0]?.visible && stack.outgoingCards[0].pageReady && compose.stage.idle,
              then: () => {
                  test.outbox = sends.records[0].outbox
                  check(card().status === "sending" && card().edge === "sending", "Sending with the light, got " + card().status + ", " + card().edge)
                  check(card().tiles.length === 1 && card().tiles[0].inert === true, "its file is shown only")
                  key(Qt.Key_J)
              } },
            { what: "J: another thread", until: () => shell.currentThread !== test.thread && shell.thread !== null,
              then: () => {
                  check(stack.outgoingCards.length === 0, "no card in another thread")
                  check(noPendingIds(), "no pending id in the thread")
                  key(Qt.Key_K)
              } },
            { what: "K: the card shows at its phase", until: () => threadShown() && card()?.visible && card().pageReady && compose.stage.idle,
              then: () => {
                  check(sends.recordOf(test.outbox)?.phase === "sending", "it is still sending")
                  check(card().status === "sending" && card().edge === "sending", "Sending with the light, got " + card().status + ", " + card().edge)
                  check(card().tiles.length === 1 && card().tiles[0].inert === true && card().tiles[0].name === "redlines.txt", "its file is shown only")
                  check(noPendingIds(), "the thread's JSON holds no pending id")
                  check(stack.newestCard !== card(), "the reader's anchor is not the card")
              } },
            { what: "it leaves", until: () => sends.recordOf(test.outbox)?.shown === "delivered" && card()?.status === "time",
              then: () => {
                  composeFile.setValue("undoSend", 5)
                  key(Qt.Key_R)
              } },
            { what: "R opens a new box", until: () => compose.replying && reply.editor.activeFocus,
              then: () => {
                  test.draftId = compose.replyState.draftId
                  type("Or at 10?")
                  key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "it counts down", until: () => sends.records.some(r => r.draftId === test.draftId && r.outbox >= 0) && toast.visible && toast.countdown,
              then: () => key(Qt.Key_Z) },
            { what: "Undo before it left gives it back", until: () => compose.replying && !sends.records.some(r => r.draftId === test.draftId),
              then: () => {
                  check(stack.outgoingCards.length === 1, "only the first reply has a card")
                  reply.discardClicked()
              } },
            { what: "the box is closed", until: () => !compose.replying,
              then: () => key(Qt.Key_J) },
            { what: "J again", until: () => shell.currentThread !== test.thread && shell.thread !== null,
              then: () => key(Qt.Key_K) },
            { what: "K: the reply taken back has no card", until: () => threadShown() && card()?.visible,
              then: () => {
                  check(stack.outgoingCards.length === 1, "one card, got " + stack.outgoingCards.length)
                  check(noPendingIds(), "the thread's JSON holds no pending id")
              } }
        ]
    }
}
