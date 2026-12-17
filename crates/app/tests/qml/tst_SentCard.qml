// env: HYPERBOX_DEMO_STATE=send-copy
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. A reply leaves while its thread shows, and its copy syncs
// (send-copy): the outgoing card shows the reply from its launch, and the copy changes nothing on
// screen: the same card object, the same messages, no pane.stay(), one card for the message.
// Away and back, the card has retired and the thread draws the copy as any message: a grab of it
// equals the grab of the outgoing card at rest, within 2/255. A reply with a file keeps its card
// while its copy's body is not here: back in the thread, the card shows, not the copy's loading
// box, and its file acts on the copy once the copy lists it.
Item {
    id: test
    readonly property bool busy: driver.busy
    readonly property int timeout: 80000

    readonly property var compose: shell.compose
    readonly property var sends: compose.sends
    readonly property var stack: shell.messageStack
    readonly property var reply: compose.replyEditor
    readonly property var flickable: shell.readerPane.flickable
    readonly property string subject: "Flight change for Friday"
    readonly property url file: Qt.resolvedUrl("../../../demo/files/redlines.txt")

    property real thread: -1
    property var card: null
    property string ids: ""
    property int holds: 0
    // A grab of the window, and the card's place in it, at rest.
    property var before: null
    property rect beforeRect
    property real copyId: -1
    property real mark: 0
    property real outbox: -1

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    TestResult { id: result }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    function record() { return sends.records[0] ?? null }
    function outgoing() { return stack.outgoingCards[0] ?? null }
    // The real card of message `id`, not an outgoing one.
    function realCard(id) {
        for (const c of stack.liveCards) if (c.messageId === id) return c
        return null
    }
    function ready(c) { return !!c && c.visible && c.pageReady }
    // The card's edge light, while one is made: a card whose message left seals it once, then it goes.
    function light(item) {
        if (item instanceof SendEdge) return item
        for (const c of item.children) {
            const found = light(c)
            if (found) return found
        }
        return null
    }
    function toEnd() { flickable.contentY = Math.max(flickable.originY, flickable.originY + flickable.contentHeight - flickable.height) }
    function idsOf(list) { return list.map(m => m.id).join() }
    // An item's place in the window, in whole pixels.
    function rectOf(item) {
        const at = item.mapToItem(null, 0, 0)
        return Qt.rect(Math.round(at.x), Math.round(at.y), Math.round(item.width), Math.round(item.height))
    }
    // The largest difference of a color channel between rect `ra` of window grab `a` and rect `rb`
    // of `b`, in 1/255 steps.
    function difference(a, ra, b, rb) {
        if (ra.width !== rb.width || ra.height !== rb.height) return "the sizes differ: " + ra.width + "×" + ra.height + " and " + rb.width + "×" + rb.height
        let worst = 0
        let at = ""
        for (let y = 0; y < ra.height; y++) {
            for (let x = 0; x < ra.width; x++) {
                const xa = ra.x + x, ya = ra.y + y, xb = rb.x + x, yb = rb.y + y
                const d = Math.max(Math.abs(a.red(xa, ya) - b.red(xb, yb)), Math.abs(a.green(xa, ya) - b.green(xb, yb)), Math.abs(a.blue(xa, ya) - b.blue(xb, yb)))
                if (d > worst) {
                    worst = d
                    at = x + "," + y
                }
            }
        }
        return worst > 2 ? "pixel " + at + " differs by " + worst + "/255" : ""
    }

    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Connections {
        target: shell.readerPane
        function onHeldChanged() { test.holds++ }
    }
    // At the window's top left: a grab of it is a grab of the window.
    Item {
        id: screen
        width: 1280
        height: 800
        AppShell { id: shell; anchors.fill: parent }
    }

    StepDriver {
        id: driver
        timeout: 15000
        steps: [
            { what: "the demo thread opens", until: () => shell.thread?.subject === test.subject && shell.messages.length === 3 && ready(stack.newestCard),
              then: () => {
                  test.thread = shell.currentThread
                  composeFile.setValue("undoSend", 0)
                  key(Qt.Key_R)
              } },
            { what: "R opens the box", until: () => compose.replying && reply.editor.activeFocus,
              then: () => {
                  type("Booked the car for 9.")
                  key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "the reply leaves, and its card shows it at rest",
              until: () => record()?.shown === "delivered" && ready(outgoing()) && outgoing().status === "time",
              then: () => {
                  test.card = outgoing()
                  test.outbox = record().outbox
                  check(test.card.messageId === -(test.outbox + 1), "the card stands for the pending id, got " + test.card.messageId)
                  check(test.card.edge === "sent" && light(test.card) === null && test.card.banner === null,
                        "no light and no note at rest, got " + test.card.edge + ", " + light(test.card))
                  check(stack.newestCard !== test.card && !stack.newestCard.outgoingCard, "the reader's anchor is the newest message, not the card")
                  check(shell.allMessages.every(m => m.id >= 0), "the thread holds no pending id")
                  test.ids = idsOf(shell.messages)
                  test.holds = 0
                  MailService.retry()
              } },
            { what: "the copy syncs", until: () => sends.copyOf(record()) >= 0 && shell.allMessages.some(m => m.id === sends.copyOf(record())),
              then: () => {
                  test.copyId = sends.copyOf(record())
                  check(stack.outgoingCard(test.outbox) === test.card, "the same card object")
                  check(test.card.target === test.copyId, "the card acts on the copy, got " + test.card.target)
                  check(idsOf(shell.messages) === test.ids, "the messages on show did not change: " + idsOf(shell.messages) + ", not " + test.ids)
                  check(test.holds === 0, "the copy did not make the reader stay, " + test.holds + " holds")
                  check(realCard(test.copyId) === null && stack.outgoingCards.length === 1, "one card for the message")
                  check(sends.coveredIds.split(",").map(Number).includes(test.copyId), "the copy is covered, got " + sends.coveredIds)
                  toEnd()
                  test.mark = Date.now()
              } },
            { what: "a grab of the card at rest", until: () => Date.now() - test.mark > 800 && ready(test.card),
              then: () => {
                  test.before = result.grabImage(screen)
                  test.beforeRect = rectOf(test.card.card)
                  key(Qt.Key_J)
              } },
            { what: "J: away from the thread, the card retires", until: () => shell.currentThread !== test.thread && sends.records.length === 0,
              then: () => {
                  check(stack.outgoingCards.length === 0, "no card off screen")
                  key(Qt.Key_K)
              } },
            { what: "K: the thread draws the copy as any message",
              until: () => shell.currentThread === test.thread && shell.messages.some(m => m.id === test.copyId) && ready(realCard(test.copyId))
                  && !realCard(test.copyId).collapsed && realCard(test.copyId).openness === 1,
              then: () => {
                  check(stack.outgoingCards.length === 0, "no outgoing card on the next visit")
                  toEnd()
                  test.mark = Date.now()
              } },
            { what: "its grab equals the outgoing card's", until: () => Date.now() - test.mark > 800,
              then: () => {
                  const after = result.grabImage(screen)
                  const why = difference(test.before, test.beforeRect, after, rectOf(realCard(test.copyId)))
                  check(why === "", "the card at rest and the copy differ: " + why)
                  key(Qt.Key_R)
              } },
            { what: "a reply with a file", until: () => compose.replying && reply.editor.activeFocus,
              then: () => {
                  type("The redlines are attached.")
                  compose.addFiles(compose.replyState.draftId, [test.file])
              } },
            { what: "its file is stored", until: () => (compose.replyState?.attachments ?? []).length === 1 && compose.fileStatus(compose.replyState) === "",
              then: () => key(Qt.Key_Return, Qt.ControlModifier) },
            { what: "it leaves with its file shown only", until: () => record()?.shown === "delivered" && ready(outgoing()) && outgoing().tiles.length === 1,
              then: () => {
                  test.card = outgoing()
                  test.outbox = record().outbox
                  check(outgoing().tiles[0].inert === true && outgoing().tiles[0].name === "redlines.txt", "the file is shown only until the copy has it")
                  MailService.retry()
              } },
            { what: "its copy syncs with no body yet", until: () => sends.copyOf(record()) >= 0 && shell.allMessages.some(m => m.id === sends.copyOf(record())),
              then: () => {
                  test.copyId = sends.copyOf(record())
                  const copy = shell.allMessages.find(m => m.id === test.copyId)
                  check(copy.loading === true, "a copy with files has no body until it downloads")
                  check(outgoing().tiles[0].inert !== true, "the file acts on the copy once the copy lists it")
                  key(Qt.Key_J)
              } },
            { what: "J: the card stays while the copy's body is not here", until: () => shell.currentThread !== test.thread && shell.thread !== null,
              then: () => {
                  check(sends.records.length === 1, "the record stays off screen")
                  key(Qt.Key_K)
              } },
            { what: "K: the card shows again, not the copy's loading box",
              until: () => shell.currentThread === test.thread && shell.thread !== null && ready(outgoing()),
              then: () => {
                  check(outgoing().target === test.copyId, "it stands for the copy")
                  check(realCard(test.copyId) === null, "no card of the copy")
                  check(!shell.messages.some(m => m.id === test.copyId), "the copy is covered")
              } }
        ]
    }
}
