// env: HYPERBOX_DEMO_STATE=send-copy-late
// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. View on the Sent pill (AppShell.viewSent), with the demo engine
// whose server's copy of a sent message comes only with a sync that a person asked for. View
// opens Sent of the send's account and asks for that sync; a skeleton row holds the copy's place
// at the top of the list until the copy's thread is listed, then that thread is selected and the
// skeleton goes. A copy that synced before View is selected at once. With no copy, the skeleton
// goes after 10 s and nothing is selected (a QML Timer runs on the animation clock: the simple
// driver keeps it on the wall clock); a search ends the wait at once. In a compact window, View
// shows the copy on the reader page.
Item {
    id: test
    width: 1280
    height: 800
    readonly property bool busy: driver.busy
    // The host's time limit (ms): the sends wait out their undo windows and syncs.
    readonly property int timeout: 60000

    readonly property var compose: shell.compose
    readonly property var reply: compose.replyEditor
    readonly property var list: shell.listPane
    readonly property var threads: shell.threads

    function check(ok, what) {
        if (!ok) console.error("FAIL: " + what)
    }
    function key(k, modifiers) {
        events.keyClick(k, modifiers ?? Qt.NoModifier, -1)
    }
    function copy(record) {
        return JSON.parse(Composer.outboxDoneJson).find(o => o.id === record.outbox)?.copy ?? null
    }
    function skeleton() {
        const head = list.listView.headerItem
        return !!head && head.objectName === "pendingTopRow" && head.visible
    }
    function selected(thread) {
        return list.currentIndex >= 0 && list.currentIndex === threads.rowOf(thread) && shell.currentThread === thread
    }

    // The sends as they went, once their Sent moment showed: a reply's card keeps its record.
    property var sent: []
    property real since: 0
    property real outbox: -1
    function noteSent(record) {
        if (record.phase === "sent" && !test.sent.some(r => r.key === record.key)) test.sent = test.sent.concat([record])
    }
    Connections {
        target: compose.sends
        function onRecordsChanged() {
            for (const r of compose.sends.records)
                if (r.shown === "delivered") test.noteSent(r)
        }
        function onReleased(record) { test.noteSent(record) }
    }

    TestEvent { id: events }
    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }

    Item {
        id: frame
        width: 1280
        height: 800
        AppShell {
            id: shell
            anchors.fill: parent
        }
    }

    StepDriver {
        id: driver
        timeout: 5000
        steps: [
            { what: "the inbox is in", until: () => shell.thread && threads.threadCount === 16,
              then: () => {
                  composeFile.setValue("undoSend", 0)
                  test.list.currentIndex = 1
              } },
            { what: "a thread opens", until: () => shell.currentThread === threads.threadId(1) && shell.thread !== null,
              then: () => test.key(Qt.Key_R) },
            { what: "R opens the reply", until: () => compose.replying,
              then: () => {
                  test.reply.editor.insert(0, "Sounds good.")
                  test.key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "it left", timeout: 10000, until: () => test.sent.length === 1,
              then: () => {
                  check(test.copy(test.sent[0]) === null, "no copy before a person asks for a sync")
                  shell.viewSent(test.sent[0])
              } },
            { what: "View opens Sent of its account with a skeleton row on top",
              until: () => shell.mailbox === "sent" && shell.scope === test.sent[0].account && test.skeleton(),
              then: () => {
                  check(test.list.pendingTop, "the list holds the place of the copy")
                  check(test.list.currentIndex === -1, "nothing is selected while the copy is on its way")
              } },
            { what: "the sync View asked for brings the copy: its thread is selected, the skeleton goes",
              timeout: 10000,
              until: () => test.copy(test.sent[0]) !== null && test.selected(test.copy(test.sent[0]).thread) && !test.skeleton(),
              then: () => {
                  check(!test.list.pendingTop, "no skeleton row")
                  shell.go(-1, "inbox", "")
              } },
            { what: "back in the inbox", until: () => shell.mailbox === "inbox" && threads.threadCount === 16 && test.list.listView.itemAtIndex(4) !== null,
              then: () => test.list.currentIndex = 4 },
            { what: "another thread opens", until: () => shell.currentThread === threads.threadId(4) && shell.thread !== null,
              then: () => test.key(Qt.Key_R) },
            { what: "its reply opens", until: () => compose.replying,
              then: () => {
                  test.reply.editor.insert(0, "See you there.")
                  test.key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "it left", timeout: 10000, until: () => test.sent.length === 2,
              then: () => MailService.retry() },
            { what: "its copy syncs before View", timeout: 10000, until: () => test.copy(test.sent[1]) !== null,
              then: () => {
                  shell.viewSent(test.sent[1])
                  // The copy's thread is also a row of the Inbox still on screen: not that row.
                  check(test.list.currentIndex === -1, "nothing is selected before Sent is listed, got row " + test.list.currentIndex)
              } },
            { what: "View selects the copy's thread at once", timeout: 3000,
              until: () => shell.mailbox === "sent" && test.selected(test.copy(test.sent[1]).thread) && !test.skeleton(),
              then: () => {
                  test.list.currentIndex = -1
                  test.since = Date.now()
                  shell.viewSent({ account: test.sent[1].account, outbox: 987654 })
              } },
            { what: "a send whose copy never comes: the skeleton row shows", until: () => test.skeleton() },
            { what: "it goes after 10 s, and nothing is selected", timeout: 12000, until: () => !test.skeleton(),
              then: () => {
                  const waited = Date.now() - test.since
                  check(waited >= 9500, "the skeleton stayed about 10 s, got " + waited + " ms")
                  check(test.list.currentIndex === -1, "nothing selected")
                  shell.viewSent({ account: test.sent[1].account, outbox: 987654 })
              } },
            { what: "the wait starts again", until: () => test.skeleton(),
              then: () => test.list.search.text = "lunch" },
            { what: "a search ends the wait and its skeleton row", timeout: 3000,
              until: () => shell.threads.searching && shell.viewing === null && !test.skeleton(),
              then: () => {
                  test.list.search.text = ""
                  shell.go(-1, "inbox", "")
                  frame.width = 600
              } },
            { what: "a compact window on the inbox", until: () => shell.compact && shell.mailbox === "inbox" && threads.threadCount === 16,
              then: () => shell.viewSent(test.sent[1]) },
            { what: "compact: View shows the list, then the copy on the reader page", timeout: 3000,
              until: () => shell.mailbox === "sent" && test.selected(test.copy(test.sent[1]).thread) && shell.page === 2,
              then: () => composeFile.setValue("undoSend", 10) },
        ]
    }
}
