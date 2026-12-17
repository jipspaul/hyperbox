import QtCore
import QtQuick
import QtTest
import Hyperbox
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. With the tray (Hyperbox runs in the background), the main
// window hides on close, and closing the last compose window then leaves Hyperbox running: the
// compose window's close never counts as the last window's close. A compose window closed during
// its send's countdown while the main window is hidden hands no pill over: a pill there would not
// show. The window hides, and the send goes on.
Item {
    id: test
    readonly property bool busy: driver.busy
    property var shell
    property bool quitAsked: false
    property bool ended: false
    readonly property var main: mainWindow.item
    readonly property var compose: shell?.compose ?? null
    property var sender: null
    property real outbox: -1

    Loader { id: mainWindow; source: "qrc:/qt/qml/Hyperbox/qml/Main.qml" }
    Connections {
        target: Qt.application
        function onAboutToQuit() { test.ended = true }
    }
    TestEvent { id: events }
    // The file the composer reads Undo send from at each send.
    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }

    function shellOf(item) {
        if (item.compose && item.listPane) return item
        for (const child of item.children) {
            const found = shellOf(child)
            if (found) return found
        }
        return null
    }
    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }

    StepDriver {
        id: driver
        windows: [mainWindow.item].concat(test.compose?.windows ?? [])
        steps: [
            { what: "the window shows its accounts",
              until: () => main?.visible && (test.shell = test.shellOf(main.contentItem))?.nav.accounts.length,
              then: () => {
                  main.runsInBackground = () => true
                  main.quitApp = () => { test.quitAsked = true }
                  compose.newMessageTo("lina@example.com")
              } },
            { what: "the sheet opens", until: () => compose.sheet.opened, then: () => {
                compose.sheet.bodyEditor.insert(0, "kept")
                compose.popOut(compose.sheet)
            } },
            { what: "the window opens", until: () => compose.windows.length === 1 && compose.windows[0].visible,
              then: () => main.close() },
            // The test's own window hides too: the compose window is then the last one on screen.
            { what: "the main window hides", until: () => !main.visible, then: () => {
                test.Window.window.visible = false
                compose.windows[0].close()
            } },
            { what: "the compose window closes", until: () => compose.windows.length === 0 && !compose.windowPool[0].visible },
            { what: "Hyperbox keeps running", until: () => driver.waited >= 300, then: () => {
                check(!test.ended && !test.quitAsked && !compose.quitting, "closing the last compose window did not quit")
                test.Window.window.visible = true
                compose.toast.dismiss()
                main.show()
            } },
            { what: "the main window shows again", until: () => main.visible && !compose.toast.visible, then: () => {
                composeFile.setValue("undoSend", 3)
                compose.newMessageTo("lina@example.com")
            } },
            { what: "a message to send from a window", until: () => compose.sheet.opened, then: () => {
                compose.sheet.subject = "From a window"
                compose.sheet.bodyEditor.insert(0, "Sent from a window.")
                compose.popOut(compose.sheet)
            } },
            { what: "its window", until: () => compose.windows.length === 1 && compose.windows[0].active, then: () => {
                test.sender = compose.windows[0]
                test.sender.form.bodyEditor.forceActiveFocus()
                events.keyClick(Qt.Key_Return, Qt.ControlModifier, -1)
            } },
            { what: "it counts down in its window", until: () => test.sender.sentOutbox >= 0 && test.sender.toast.opened, then: () => {
                test.outbox = test.sender.sentOutbox
                main.close()
            } },
            { what: "the main window hides", until: () => !main.visible, then: () => test.sender.close() },
            { what: "the window hides, and no pill moves", until: () => !test.sender.visible, then: () => {
                check(!compose.toast.visible, "no pill in the hidden main window")
                check(compose.sends.recordOf(test.outbox)?.slot === test.sender, "the send keeps its window")
            } },
            // Its record goes once the stage has marked it shown, a turn after the outcome.
            { what: "the send goes on", until: () => JSON.parse(Composer.outboxDoneJson).some(o => o.id === test.outbox && o.how === "sent")
                                                     && compose.sends.records.length === 0,
              then: () => {
                  check(!compose.toast.visible, "it left with no pill in the hidden main window")
                  composeFile.setValue("undoSend", 10)
                  main.runsInBackground = () => false
                  main.show()
              } },
            { what: "the main window shows", until: () => main.visible },
        ]
    }
}
