// env: HYPERBOX_DEMO_STATE=send-offline
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. A reply that waits for the network, in the list, with the demo
// engine: every send fails with no network until a person refreshes. At its launch the row moves
// to the top with the time it left (on the demo's clock) and shows it is queued; each new try
// while offline (each with its own Date) and the try that works leave the row where it is, with
// that time; once it left, its time is the Date that left.
Item {
    id: test
    width: 1280
    height: 800
    readonly property bool busy: driver.busy
    // The host's time limit (ms): the sends wait out their undo windows and syncs.
    readonly property int timeout: 40000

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
    function row() {
        const at = threads.rowOf(thread)
        return at < 0 ? null : list.listView.itemAtIndex(at)
    }
    function entries() { return JSON.parse(compose.sends.listSending) }
    function outbox() { return JSON.parse(Composer.outboxJson) }
    function outcome() { return JSON.parse(Composer.outboxDoneJson).find(o => o.id === test.sent) ?? null }

    property real thread: -1
    property real sent: -1
    property int before: 0
    // The row's date at the launch (Unix seconds), and when the launch showed (ms).
    property real launched: -1
    property real launchedMs: 0
    // The row's place and date at each tick while the send waits and tries again.
    property var moved: []
    function watch() {
        const r = row()
        const now = threads.rowOf(thread) + " " + r?.model.date
        if ((threads.rowOf(thread) !== 0 || r?.model.date !== launched) && moved[moved.length - 1] !== now)
            moved = moved.concat([now])
    }
    Connections {
        target: Composer
        function onSent(key, outbox) { test.sent = outbox }
    }

    TestEvent { id: events }
    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }

    Item {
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
            { what: "the inbox is in", until: () => shell.thread && threads.threadCount === 16 && test.list.listView.itemAtIndex(3) !== null,
              then: () => {
                  composeFile.setValue("undoSend", 0)
                  test.thread = threads.threadId(3)
                  test.before = test.list.listView.itemAtIndex(3).count
                  test.list.currentIndex = 3
              } },
            { what: "its fourth thread opens", until: () => shell.currentThread === test.thread && shell.thread !== null,
              then: () => test.key(Qt.Key_R) },
            { what: "R opens the reply", until: () => compose.replying,
              then: () => {
                  test.reply.editor.insert(0, "On my way.")
                  test.key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "the send waits for the network: the row is on top and queued", timeout: 10000,
              until: () => test.entries().length === 1 && threads.rowOf(test.thread) === 0 && test.row()?.status === "queued",
              then: () => {
                  const entry = test.entries()[0]
                  test.launched = test.row().model.date
                  test.launchedMs = Date.now()
                  check(test.launched === entry.date, "the date it left, got " + test.launched)
                  check(entry.date === Math.floor(Format.now / 1000), "the launch on the clock the list shows (the demo's), got " + entry.date)
                  check(test.row().time === Format.displayTime(entry.date), "its time, got " + test.row().time)
                  check(test.row().count === test.before + 1, "one message more")
                  check(test.outbox().length === 1, "it waits in the Outbox")
              } },
            // The first wait after a failure is 2.5 to 5 s: a new try with a new Date comes.
            { what: "new tries while offline leave the row where it is", timeout: 10000,
              until: () => {
                  test.watch()
                  return Date.now() - test.launchedMs >= 6000
                      && JSON.parse(MailService.accountStatesJson).some(s => s.state === "offline")
              },
              then: () => MailService.retry() },
            { what: "the try that works leaves it there too", timeout: 10000,
              until: () => {
                  if (test.outcome()?.how !== "sent") test.watch()
                  return test.outcome()?.how === "sent" && test.outbox().length === 0
              },
              then: () => {
                  check(test.moved.length === 0, "the row moved while it tried: " + test.moved.join(", "))
                  check(test.entries()[0]?.date === test.outcome().date, "the entry takes the Date that left")
              } },
            { what: "its time is the Date that left", until: () => test.row()?.model.date === test.outcome().date,
              then: () => {
                  check(test.row().time === Format.displayTime(test.outcome().date), "its time, got " + test.row().time)
                  check(threads.rowOf(test.thread) === 0, "on top")
                  composeFile.setValue("undoSend", 10)
              } },
        ]
    }
}
