// env: HYPERBOX_DEMO_STATE=send-slow
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. With Undo send off, a reply whose card does not come in time
// (here the reader never makes it) shows its send in the pill: Sending while the demo server takes
// it (3 s), then Sent.
Item {
    id: test
    readonly property bool busy: driver.busy
    readonly property int timeout: 30000
    readonly property var compose: shell.compose
    readonly property var reply: compose.replyEditor
    readonly property var toast: compose.toast
    readonly property var stack: shell.messageStack

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Item {
        width: 1280
        height: 800
        AppShell { id: shell; anchors.fill: parent }
    }

    property var said: []
    Connections {
        target: test.toast
        function onMessageChanged() { if (test.toast.visible) test.said = test.said.concat([test.toast.message]) }
        function onVisibleChanged() { if (test.toast.visible) test.said = test.said.concat([test.toast.message]) }
    }

    StepDriver {
        id: driver
        timeout: 8000
        steps: [
            { what: "Undo send off; the demo thread opens", until: () => shell.thread?.subject === "Flight change for Friday" && compose.message >= 0,
              then: () => {
                  composeFile.setValue("undoSend", 0)
                  Composer.setUndoWindow(0)
                  test.key(Qt.Key_R)
              } },
            { what: "a reply, its box open", until: () => compose.replying && reply.editor.activeFocus, then: () => {
                  reply.editor.insert(0, "Thursday works for me.")
                  // The reader makes no outgoing card.
                  test.stack.outgoing = []
                  test.key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "its send shows in the pill", until: () => test.said.some(m => m.startsWith("Sending")),
              then: () => test.check(!compose.replying, "the box let the reply go") },
            { what: "then Sent", until: () => test.said.some(m => m.startsWith("Sent")),
              then: () => composeFile.setValue("undoSend", 10) }
        ]
    }
}
