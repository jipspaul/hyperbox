// env: HYPERBOX_DEMO_STATE=send-slow
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. The demo server takes each send after 3 s. A reply counts down
// in its pill; Send now ends its window, and the pill goes at once, while the message is still on
// its way: the engine ended the countdown, whatever the toast's own clock says. When it has left,
// its card in the thread keeps its record, and no other record is left.
Item {
    id: test
    readonly property bool busy: driver.busy
    readonly property var compose: shell.compose
    readonly property var reply: compose.replyEditor
    readonly property var toast: compose.toast
    readonly property var rows: JSON.parse(Composer.outboxJson)
    property real outbox: -1
    property real mark: 0

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function phase() { return compose.sends.recordOf(test.outbox)?.phase ?? "gone" }
    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Item {
        width: 1280
        height: 800
        AppShell { id: shell; anchors.fill: parent }
    }

    StepDriver {
        id: driver
        timeout: 8000
        steps: [
            { what: "the demo thread opens", until: () => shell.thread?.subject === "Flight change for Friday" && compose.message >= 0,
              then: () => {
                  composeFile.setValue("undoSend", 10)
                  test.key(Qt.Key_R)
              } },
            { what: "a reply", until: () => compose.replying && reply.editor.activeFocus, then: () => {
                reply.editor.insert(0, "On its way.")
                test.key(Qt.Key_Return, Qt.ControlModifier)
            } },
            { what: "its countdown", until: () => toast.opened && toast.countdown && test.rows.length === 1, then: () => {
                test.outbox = test.rows[0].id
                // Send now, as the Outbox does.
                Composer.retry(test.outbox)
                test.mark = Date.now()
            } },
            { what: "the window ends with the engine's claim", until: () => test.phase() === "sending" },
            { what: "the pill goes while it leaves", until: () => !(toast.visible && toast.countdown), then: () => {
                test.check(Date.now() - test.mark < 2000 && test.phase() === "sending",
                           "the pill went " + (Date.now() - test.mark) + " ms after Send now, the send " + test.phase())
            } },
            { what: "it left, and its card keeps its record",
              until: () => test.phase() === "sent" && test.rows.length === 0 && compose.sends.recordOf(test.outbox)?.shown === "delivered",
              then: () => test.check(compose.sends.records.length === 1 && shell.messageStack.outgoingCards.length === 1,
                                     "one record, with its card; got " + compose.sends.records.length + " and " + shell.messageStack.outgoingCards.length) },
        ]
    }
}
