// env: HYPERBOX_DEMO_STATE=send-slow
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. A reply counts down, then takes 3 s at the server (send-slow), and
// no sync reloads its thread. Its page is laid out during the countdown, also with Settings ›
// Advanced › Prepare messages off, so its card has its final height in its first frame. From the
// ack to the Sent message, the reader's messages never change, and the stack makes one card: the
// outgoing one.
Item {
    id: test
    readonly property bool busy: driver.busy
    readonly property int timeout: 80000

    readonly property var compose: shell.compose
    readonly property var sends: compose.sends
    readonly property var stack: shell.messageStack
    readonly property var reply: compose.replyEditor
    readonly property string subject: "Flight change for Friday"
    readonly property var cards: stack.children.find(c => typeof c.itemAt === "function" && c.model?.get !== undefined) ?? null

    property string draftId
    property bool counting: false
    property string ids
    property int idChanges: 0
    property int added: 0
    property int removed: 0
    property var heights: []
    property Item card: null

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    function record() { return sends.records.find(r => r.draftId === test.draftId) ?? null }
    function idsOf(list) { return list.map(m => m.id).join() }
    function start() {
        test.ids = idsOf(shell.messages)
        test.idChanges = 0
        test.added = 0
        test.removed = 0
        test.heights = []
        test.card = null
        test.counting = true
    }
    // From the ack to the Sent message: the messages, the stack's cards, and the card's height in
    // each frame from its first.
    function settled(what) {
        test.counting = false
        check(test.idChanges === 0, what + ": the reader's messages changed " + test.idChanges + " times")
        check(test.added === 1 && test.removed === 0, what + ": the stack made " + test.added + " and dropped " + test.removed + " cards")
        const final = test.card ? test.card.height : -1
        check(test.heights.length > 0 && test.heights.every(h => Math.abs(h - final) < 1),
              what + ": the card's height moved from its first frame: " + test.heights.slice(0, 6).join(", ") + " … " + final)
    }

    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Connections {
        target: shell
        function onMessagesChanged() { if (test.counting && test.idsOf(shell.messages) !== test.ids) test.idChanges++ }
    }
    Connections {
        target: test.cards
        function onItemAdded(index, item) { if (test.counting) test.added++ }
        function onItemRemoved(index, item) { if (test.counting) test.removed++ }
    }
    Connections {
        target: test.stack
        function onOutgoingCardAdded(outbox, card) { if (test.counting) test.card = card }
    }
    Connections {
        target: test.Window.window
        function onFrameSwapped() { if (test.counting && test.card?.visible) test.heights = test.heights.concat([test.card.height]) }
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
                  check(test.cards !== null, "the stack's cards")
                  composeFile.setValue("undoSend", 5)
                  key(Qt.Key_R)
              } },
            { what: "R opens the box", until: () => compose.replying && reply.editor.activeFocus,
              then: () => {
                  test.draftId = compose.replyState.draftId
                  type("Booked the car for 9.")
                  key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "the ack", until: () => record()?.outbox >= 0, then: () => test.start() },
            { what: "its page is laid out during the countdown", until: () => stack.pendingPages[-(record().outbox + 1)]?.measured === true },
            { what: "it leaves and settles", until: () => record()?.shown === "delivered" && test.card?.status === "time",
              then: () => {
                  test.settled("Prepare messages on")
                  shell.preparedPages = 0
                  key(Qt.Key_R)
              } },
            { what: "R opens a new box", until: () => compose.replying && reply.editor.activeFocus,
              then: () => {
                  test.draftId = compose.replyState.draftId
                  type("Or at 10?")
                  key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "its ack", until: () => record()?.outbox >= 0, then: () => test.start() },
            { what: "its page is laid out with Prepare messages off", until: () => stack.pendingPages[-(record().outbox + 1)]?.measured === true },
            { what: "it leaves and settles too", until: () => record()?.shown === "delivered" && test.card?.status === "time",
              then: () => test.settled("Prepare messages off") }
        ]
    }
}
