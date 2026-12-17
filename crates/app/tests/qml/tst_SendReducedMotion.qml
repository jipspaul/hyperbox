// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
// env: HYPERBOX_DEMO_STATE=send-slow
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. At reduced motion a send moves nothing: no SendShell shows in the
// window, and the card comes with 200 ms crossfades. A reply's pill gives way to its card,
// which fades in over 200 ms, and its list row shows a still send icon while it is on its way (the
// server takes each send 3 s here); with Undo send off the box crossfades into the card in 200 ms,
// timed from the moment the box goes.
Item {
    id: test
    readonly property bool busy: driver.busy
    // The host's time limit: these steps run longer than its default on a loaded machine.
    readonly property int timeout: 40000
    readonly property var compose: shell.compose
    readonly property var reply: compose.replyEditor
    readonly property var toast: compose.toast
    readonly property var sends: compose.sends
    readonly property var cards: compose.stage?.cards ?? null
    readonly property var stack: shell.messageStack

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    // Reduced motion before the shell exists: nothing may make a shell.
    Component.onCompleted: Theme.motionScale = 0
    Item {
        width: 1280
        height: 800
        AppShell { id: shell; anchors.fill: parent }
    }

    function newest() { return sends.records.filter(r => r.mode === "now").slice(-1)[0] ?? null }
    function cardOf(r) { return r ? stack.outgoingCard(r.outbox) : null }
    // Every SendShell that shows in the window.
    function shells(item) {
        let n = item instanceof SendShell && item.visible ? 1 : 0
        for (const c of item.children) n += shells(c)
        return n
    }

    property var log: []
    property var at: ({})
    // When each step of the stage began, by "step@key": a card's step can wait for its page.
    property var began: ({})
    Connections {
        target: test.compose.stage
        function onRunningChanged() {
            const plays = test.compose.stage.plays
            for (const k of Object.keys(plays))
                if (plays[k].step && test.began[plays[k].step + "@" + k] === undefined)
                    test.began = Object.assign({}, test.began, { [plays[k].step + "@" + k]: Date.now() })
        }
    }
    Connections {
        target: test.cards
        function onLanded(key, step) {
            test.log = test.log.concat([step + "@" + key])
            test.at = Object.assign({}, test.at, { [step + "@" + key]: Date.now() })
        }
    }
    property real lastFrame: 0
    property real longest: 0
    Connections {
        target: test.Window.window
        function onFrameSwapped() {
            const now = Date.now()
            if (test.lastFrame > 0) test.longest = Math.max(test.longest, now - test.lastFrame)
            test.lastFrame = now
        }
    }
    // A crossfade lasts 200 ms: a step that starts at `from` lands by then.
    function crossfaded(entry, from, what) {
        const took = at[entry] - from
        check(took >= 180 && took <= 220 + 3 * longest, what + " crossfades in 200 ms: " + took + " ms")
    }

    property var sent: null
    property real wentAt: 0
    property real thread: -1
    // When the reply box went last.
    property real leftAt: 0
    Connections {
        target: test.compose
        function onReplyingChanged() { if (!test.compose.replying) test.leftAt = Date.now() }
    }
    function row() {
        const at = shell.threads.rowOf(test.thread)
        return at < 0 ? null : shell.listPane.listView.itemAtIndex(at)
    }
    function find(item, match) {
        if (match(item)) return item
        for (const c of item.children) {
            const hit = find(c, match)
            if (hit) return hit
        }
        return null
    }

    StepDriver {
        id: driver
        timeout: 8000
        steps: [
            { what: "the demo thread opens", until: () => shell.thread?.subject === "Flight change for Friday" && compose.message >= 0,
              then: () => {
                  composeFile.setValue("undoSend", 5)
                  test.thread = shell.currentThread
                  test.key(Qt.Key_R)
              } },
            { what: "a reply", until: () => compose.replying && reply.editor.activeFocus, then: () => {
                  reply.editor.insert(0, "Thursday works for me.")
                  test.key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "its pill; Send now", until: () => test.newest()?.shown === "pending" && toast.opened, then: () => {
                  test.sent = test.newest()
                  test.check(test.shells(test.Window.window.contentItem) === 0, "no shell shows for the fold")
                  Composer.retry(test.sent.outbox)
              } },
            { what: "the pill gives way to the card, which fades in", timeout: 6000,
              until: () => test.log.some(e => e === "rise@" + test.sent.key || e === "arrive@" + test.sent.key), then: () => {
                  const r = test.sent
                  const step = test.log.includes("rise@" + r.key) ? "rise" : "arrive"
                  test.check(test.at["launch@" + r.key] !== undefined, "the launch came first")
                  test.crossfaded(step + "@" + r.key, test.began[step + "@" + r.key], "the card")
                  test.check(test.shells(test.Window.window.contentItem) === 0, "no shell shows")
                  test.check(!toast.visible, "the pill went")
                  const card = test.cardOf(r)
                  test.check(card.opacity === 1 && card.card.y === 0, "the card shows, with no slide")
              } },
            { what: "its row says it is on its way", until: () => test.row()?.shownStatus === "sending", then: () => {
                  const row = test.row()
                  test.check(!!test.find(row, i => i.objectName === "stillSendingStatus"), "a still send icon")
                  test.check(!test.find(row, i => i instanceof Spinner), "no spinner and no text in its place")
              } },
            { what: "it leaves", until: () => test.log.includes("sentCard@" + test.sent.key), timeout: 8000, then: () => {
                  test.check(test.shells(test.Window.window.contentItem) === 0, "no shell for the Sent moment")
                  composeFile.setValue("undoSend", 0)
                  Composer.setUndoWindow(0)
                  test.key(Qt.Key_R)
              } },
            { what: "Undo send off: a reply", until: () => compose.replying && reply.editor.activeFocus, then: () => {
                  reply.editor.insert(0, "And the projector.")
                  test.key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "the box goes", until: () => !compose.replying, layout: false, then: () => {
                  test.sent = test.newest()
                  test.wentAt = test.leftAt
              } },
            { what: "the box crossfades into the card", timeout: 6000,
              until: () => test.log.some(e => e === "directRise@" + test.sent.key || e === "arrive@" + test.sent.key), then: () => {
                  const r = test.sent
                  test.check(test.log.includes("directRise@" + r.key), "the box went into its card: " + test.log.join(", "))
                  test.crossfaded("directRise@" + r.key, test.wentAt, "the box")
                  test.check(test.shells(test.Window.window.contentItem) === 0, "no shell shows")
                  composeFile.setValue("undoSend", 10)
                  Composer.setUndoWindow(10)
              } },
        ]
    }
}
