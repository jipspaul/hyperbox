// env: HYPERBOX_DEMO_STATE=send-copy
// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. The Sent moment on your card, in its order: the light seals and
// the card lifts while the reader holds its updates (the seal and the lift only), Sent shows, the
// time 1900 ms later, and then the ReplyBar comes. The server's copy (the demo brings it with the
// next sync) that comes during the seal rebuilds no stack until the hold ends; one that comes
// during the status steps changes nothing that shows: the same card covers it, Sent stays until
// the time shows.
Item {
    id: test
    readonly property bool busy: driver.busy
    // The host's time limit: these steps run longer than its default on a loaded machine.
    readonly property int timeout: 60000
    readonly property var compose: shell.compose
    readonly property var reply: compose.replyEditor
    readonly property var toast: compose.toast
    readonly property var sends: compose.sends
    readonly property var stage: compose.stage
    readonly property var cards: stage?.cards ?? null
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

    function newest() { return sends.records.filter(r => r.mode === "now").slice(-1)[0] ?? null }
    function cardOf(r) { return r ? stack.outgoingCard(r.outbox) : null }
    function find(item, match) {
        for (const c of item.children) {
            if (match(c)) return c
            const found = find(c, match)
            if (found) return found
        }
        return null
    }
    function replyBar() { return find(shell, i => i.forwardClicked !== undefined && i.name !== undefined) }

    // The Sent moment's events, in order, with their times.
    property var events_: []
    function note(what) { events_ = events_.concat([{ what, at: Date.now() }]) }
    // The first `what` at or after `since`.
    function timeOf(what, since) { return events_.find(e => e.what === what && e.at >= since)?.at ?? -1 }
    property var log: []
    Connections {
        target: test.cards
        function onLanded(key, step) {
            test.log = test.log.concat([step + "@" + key])
            test.note(step)
        }
        function onHoldReader(key, on) { test.note(on ? "hold" : "free") }
    }
    // Stack rebuilds while the reader holds: none may come.
    property int heldRebuilds: 0
    Connections {
        target: test.stack
        function onItemsChanged() {
            test.note("rebuild")
            if (test.stage?.reader?.hold) test.heldRebuilds++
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

    property var sent: null
    property Item card: null
    property real sentAt: 0

    function sendReply(text) {
        reply.editor.insert(0, text)
        key(Qt.Key_Return, Qt.ControlModifier)
    }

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
            { what: "a reply", until: () => compose.replying && reply.editor.activeFocus, then: () => test.sendReply("Thursday works for me.") },
            { what: "its pill; Send now", until: () => test.newest()?.shown === "pending" && toast.opened, then: () => {
                  test.sent = test.newest()
                  Composer.retry(test.sent.outbox)
              } },
            { what: "the Sent moment starts: the seal, Sent, and the reader holds", layout: false, timeout: 6000,
              until: () => test.cardOf(test.sent)?.status === "sent", then: () => {
                  test.card = test.cardOf(test.sent)
                  test.sentAt = Date.now()
                  test.check(test.card.edge === "sent", "the light seals")
                  test.check(test.stage.reader.hold, "the reader holds during the seal")
                  test.check(!test.replyBar()?.visible, "no ReplyBar during the Sent moment")
                  // The server's copy comes with this sync, during the seal.
                  MailService.retry()
              } },
            { what: "the hold ends with the lift", until: () => test.timeOf("free", test.sentAt) > 0, layout: false, timeout: 3000, then: () => {
                  const lift = Theme.spring.bouncy.duration
                  const took = test.timeOf("free", test.sentAt) - test.sentAt
                  test.check(took >= 0.8 * lift && took <= 1.1 * lift + 3 * test.longest, "the hold covers the seal and the lift: " + took + " ms for " + lift)
                  test.check(test.card.status === "sent", "Sent stays after the lift")
              } },
            { what: "the time shows, then the step lands", until: () => test.log.includes("sentCard@" + test.sent.key), timeout: 4000, then: () => {
                  const took = test.timeOf("sentCard", test.sentAt) - test.sentAt
                  test.check(took >= 0.9 * 1900 && took <= 1.1 * 1900 + 3 * test.longest, "the time shows 1900 ms after Sent: " + took + " ms")
                  test.check(test.card.status === "time", "the time shows")
                  test.check(test.heldRebuilds === 0, "no stack rebuilt while the reader held: " + test.heldRebuilds)
                  test.check(test.cardOf(test.sent) === test.card, "the same card covers the copy")
              } },
            { what: "then the ReplyBar comes", until: () => test.replyBar()?.visible === true, timeout: 3000 },

            // A copy during the status steps.
            { what: "a second reply", then: () => test.key(Qt.Key_R) },
            { what: "it is typed", until: () => compose.replying && reply.editor.activeFocus, then: () => test.sendReply("And the projector.") },
            { what: "its pill; Send now", until: () => test.newest()?.key !== test.sent.key && test.newest()?.shown === "pending" && toast.opened,
              then: () => {
                  test.sent = test.newest()
                  Composer.retry(test.sent.outbox)
              } },
            { what: "its Sent moment", until: () => test.cardOf(test.sent)?.status === "sent", layout: false, timeout: 6000, then: () => {
                  test.card = test.cardOf(test.sent)
                  test.sentAt = Date.now()
              } },
            { what: "the hold ends; the copy comes during the status steps", until: () => test.timeOf("free", test.sentAt) > 0, layout: false, timeout: 3000,
              then: () => MailService.retry() },
            { what: "the copy is in while Sent shows", until: () => test.card.copyId >= 0 || test.log.includes("sentCard@" + test.sent.key), layout: false, timeout: 3000,
              then: () => {
                  test.check(test.card.copyId >= 0, "the copy came during the status steps")
                  test.check(test.cardOf(test.sent) === test.card && test.card.status === "sent", "nothing shows of it: the same card, still Sent")
              } },
            // The time shows once the tracker hears that the Sent moment landed, a turn later.
            { what: "the time shows on the same card", until: () => test.log.includes("sentCard@" + test.sent.key) && test.card?.status === "time",
              timeout: 4000, then: () => test.check(test.cardOf(test.sent) === test.card, "the same card shows the time") },
        ]
    }
}
