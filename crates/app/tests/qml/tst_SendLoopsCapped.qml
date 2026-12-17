// env: HYPERBOX_DEMO_STATE=send-offline
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. A light that runs on with nobody looking keeps the render loop
// busy. A reply that waits offline (the demo has no network for it) shows Queued with its slow,
// dim light. While the window is not active the light runs its two laps, then rests as a still
// edge: no animation of the card runs. A window that is active again runs it again.
Item {
    id: test
    readonly property bool busy: driver.busy
    // The host's time limit: these steps run longer than its default on a loaded machine.
    readonly property int timeout: 60000
    readonly property var compose: shell.compose
    readonly property var reply: compose.replyEditor
    readonly property var toast: compose.toast
    readonly property var sends: compose.sends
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
    // A window that takes the activation, as another app would: a top-level one, as the
    // offscreen platform moves the activation only to a window with no transient parent.
    Window {
        id: other
        transientParent: null
        width: 200
        height: 120
        visible: false
    }

    function newest() { return sends.records.filter(r => r.mode === "now").slice(-1)[0] ?? null }
    function cardOf(r) { return r ? stack.outgoingCard(r.outbox) : null }
    function find(item, match) {
        if (match(item)) return item
        for (const c of item.children) {
            const found = find(c, match)
            if (found) return found
        }
        return null
    }
    // The animations that run in `item` and its parts, counted through each object's data: an
    // animator dirties no item, so a walk of the items alone cannot see it.
    function running(item) {
        let n = 0
        for (let i = 0; i < item.data.length; i++) {
            const d = item.data[i]
            if (d instanceof Animation && d.running) n++
            if (d instanceof Animation) n += runningIn(d)
            if (d instanceof Item) n += running(d)
        }
        return n
    }
    function runningIn(group) {
        let n = 0
        for (const a of group.animations ?? []) n += (a.running ? 1 : 0) + runningIn(a)
        return n
    }
    function edgeOf(card) { return card ? find(card, i => i instanceof SendEdge) : null }

    property var sent: null
    property Item card: null

    StepDriver {
        id: driver
        timeout: 8000
        steps: [
            { what: "motion on; the demo thread opens", until: () => shell.thread?.subject === "Flight change for Friday" && compose.message >= 0,
              then: () => {
                  Theme.motionScale = 1
                  composeFile.setValue("undoSend", 5)
                  test.key(Qt.Key_R)
              } },
            { what: "a reply", until: () => compose.replying && reply.editor.activeFocus, then: () => {
                  reply.editor.insert(0, "Thursday works for me.")
                  test.key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "its pill; Send now", until: () => test.newest()?.shown === "pending" && toast.opened, then: () => {
                  test.sent = test.newest()
                  Composer.retry(test.sent.outbox)
              } },
            { what: "it waits offline: Queued, with its slow light", timeout: 10000,
              until: () => test.cardOf(test.sent)?.status === "queued" && test.edgeOf(test.cardOf(test.sent))?.mode === "queued"
                  && !compose.stage.cards.busy,
              then: () => {
                  test.card = test.cardOf(test.sent)
                  test.check(test.running(test.card) > 0, "the light runs while the window is active")
                  other.visible = true
                  other.requestActivate()
              } },
            { what: "another window is active", until: () => !test.Window.window.active },
            { what: "two laps later the light rests and nothing runs", timeout: 2 * 7000 + 3000,
              until: () => test.edgeOf(test.card)?.capped === true && test.running(test.card) === 0,
              then: () => {
                  test.check(test.card.status === "queued", "the card still says Queued")
                  test.check(test.edgeOf(test.card).mode === "queued", "the edge stays, still")
                  test.Window.window.requestActivate()
              } },
            { what: "active again, the light runs again", until: () => test.Window.window.active && test.running(test.card) > 0, timeout: 3000,
              then: () => {
                  test.check(test.edgeOf(test.card).capped === false, "the cap is gone")
                  other.visible = false
              } },
        ]
    }
}
