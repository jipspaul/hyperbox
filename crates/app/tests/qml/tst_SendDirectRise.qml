// env: HYPERBOX_DEMO_STATE=send-slow
// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. With Undo send off, a reply goes straight from its box into your
// card (the demo server takes each send 3 s after its claim): no pill shows, and nothing offers
// Undo. The composer lets the reply go once the box's still holds, the card it answers closes up,
// and the box rises into your card, which shows Sending at the landing and its light 372 ms later;
// then the Sent moment and the time. With the reader short of its end, the shell flies to the
// card's place once the card it answers has closed. The page moves only through the glide, and no
// shell is left.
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
    readonly property var flick: shell.readerPane.flickable

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Item {
        width: 1280
        height: 800
        AppShell { id: shell; anchors.fill: parent }
    }

    function newest() { return sends.records.filter(r => r.mode === "now").slice(-1)[0] ?? null }
    function cardOf(r) { return r ? stack.outgoingCard(r.outbox) : null }
    // The card motions' shell, and where it flies to (in the window) while it runs.
    function riseShell() {
        for (const layer of test.cards.children)
            for (const c of layer.children)
                if (c instanceof Loader) return c.item
        return null
    }
    property point shellTo: Qt.point(-1, -1)
    // The page's height held for 300 ms: the box that opened has its full height.
    property real lastHeight: -1
    property real heightSince: 0
    function settled() {
        const h = test.flick.contentHeight
        if (h !== test.lastHeight) {
            test.lastHeight = h
            test.heightSince = Date.now()
            return false
        }
        return Date.now() - test.heightSince >= 300
    }
    function shells(item) {
        let found = []
        for (const c of item.children) {
            if (c instanceof SendShell && c.visible) found.push(c)
            found = found.concat(shells(c))
        }
        return found
    }

    property var log: []
    property var at: ({})
    Connections {
        target: test.cards
        function onLanded(key, step) {
            test.log = test.log.concat([step + "@" + key])
            test.at = Object.assign({}, test.at, { [step + "@" + key]: Date.now() })
        }
        function onHoldReader(key, on) { test.holds = test.holds.concat([on]) }
    }
    property var holds: []
    // A pill with Undo never shows during the send, in any frame.
    property int undoPills: 0
    property bool watching: false
    property real lastFrame: 0
    property real longest: 0
    Connections {
        target: test.Window.window
        function onFrameSwapped() {
            if (test.watching && test.toast.visible && test.toast.action === "Undo") test.undoPills++
            const shell = test.watching ? test.riseShell() : null
            if (shell?.running) test.shellTo = shell.parent.mapToItem(null, shell.to.x, shell.to.y)
            const now = Date.now()
            if (test.lastFrame > 0) test.longest = Math.max(test.longest, now - test.lastFrame)
            test.lastFrame = now
        }
    }

    property var sent: null
    property real sentAt: 0
    property real wentAt: 0
    property bool shellAfterGo: false

    StepDriver {
        id: driver
        timeout: 8000
        steps: [
            { what: "motion on, Undo send off; the demo thread opens", until: () => shell.thread?.subject === "Flight change for Friday" && compose.message >= 0,
              then: () => {
                  Theme.motionScale = 1
                  composeFile.setValue("undoSend", 0)
                  Composer.setUndoWindow(0)
                  test.key(Qt.Key_R)
              } },
            { what: "a reply, its box open", until: () => compose.replying && reply.editor.activeFocus && test.settled(), then: () => {
                  reply.editor.insert(0, "Thursday works for me.")
                  // Short of the reader's end.
                  const end = Math.max(test.flick.originY, test.flick.originY + test.flick.contentHeight - test.flick.height)
                  test.flick.contentY = Math.max(test.flick.originY, end - 60)
                  test.check(!test.flick.atYEnd, "the reader is short of its end")
                  test.watching = true
                  test.sentAt = Date.now()
                  test.key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "the composer lets it go as the shell carries the box", until: () => !compose.replying, layout: false, then: () => {
                  test.sent = test.newest()
                  test.wentAt = Date.now()
                  test.check(test.sent !== null && test.sent.undoMs === 0, "a send with Undo off")
              } },
            { what: "the box rises into the card", until: () => test.log.some(e => e.startsWith("directRise@") || e.startsWith("arrive@")), timeout: 6000,
              then: () => {
                  const r = test.sent, card = test.cardOf(r)
                  test.check(test.log.includes("directRise@" + r.key), "the box rose into its card: " + test.log.join(", "))
                  test.check(!test.log.includes("launch@" + r.key), "no pill launched")
                  const took = test.at["directRise@" + r.key] - test.wentAt
                  const time = Theme.spring.shell.duration + Math.round(0.6 * Theme.spring.smooth.duration)
                  test.check(took >= 0.9 * time && took <= 1.1 * time + 3 * test.longest,
                             "it lands the shell's time and the light's delay after the go: " + took + " ms for " + time)
                  test.check(test.holds.length === 2 && test.holds[0] === true && test.holds[1] === false, "the reader held for the shell only: " + test.holds)
                  test.check(card && card.opacity === 1 && card.card.y === 0, "the card shows")
                  // The page can still settle a pixel or two after the shell set off (its last
                  // layouts under load); a shell aimed before the card it answers closed missed
                  // by the box's height.
                  const at = card.card.mapToItem(null, 0, 0)
                  test.check(Math.abs(test.shellTo.y - at.y) < 4 && Math.abs(test.shellTo.x - at.x) < 2,
                             "the shell flew to the card's place: " + test.shellTo + " for " + at)
                  test.check(card.status === "sending" && card.edge === "sending", "Sending and its light, got " + card.status + ", " + card.edge)
                  test.check(test.shells(test.Window.window.contentItem).length === 0, "no shell is left")
              } },
            { what: "then Sent, then the time", until: () => test.log.includes("sentCard@" + test.sent.key), timeout: 8000, then: () => {
                  test.check(test.cardOf(test.sent)?.status === "time", "the time shows")
                  test.check(test.undoPills === 0, "no pill offered Undo, frames: " + test.undoPills)
                  test.watching = false
                  composeFile.setValue("undoSend", 10)
                  Composer.setUndoWindow(10)
              } },
        ]
    }
}
