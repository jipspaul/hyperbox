// env: HYPERBOX_DEMO_STATE=send-copy
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. Your reply that left is your message in the thread before its
// copy syncs (send-copy): the reply bar answers it and names its first recipient; with the focus in
// its card, I shows its details, and R opens the box in that card, to your To, quoting your text.
// The copy syncs while the box is open: the box stays in the card, and the reply takes the copy's
// id. Then the bar, R, Shift R and F act on the copy.
Item {
    id: test
    readonly property bool busy: driver.busy
    readonly property int timeout: 80000

    readonly property var compose: shell.compose
    readonly property var sends: compose.sends
    readonly property var stack: shell.messageStack
    readonly property var reply: compose.replyEditor
    readonly property string subject: "Flight change for Friday"

    property real outbox: -1
    readonly property real pendingId: -(outbox + 1)
    property real copyId: -1
    property string quote
    property bool sampling: false
    property int frames: 0
    property int away: 0

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    function click(item) { events.mouseClick(item, item.width / 2, item.height / 2, Qt.LeftButton, Qt.NoModifier, -1) }
    function find(item, match) {
        for (const c of item.children) {
            if (match(c)) return c
            const found = find(c, match)
            if (found) return found
        }
        return null
    }
    function card() { return stack.outgoingCard(test.outbox) }
    function replyBar() { return find(shell, i => i.forwardClicked !== undefined && i.name !== undefined) }
    // The card whose reply slot holds the box.
    function hostOf(item) {
        for (let p = item.parent; p; p = p.parent)
            if (p.replying !== undefined && p.reply !== undefined) return p
        return null
    }
    function focusCard() { card().card.focusHeader(Qt.TabFocusReason) }

    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Connections {
        target: Composer
        function onQuoteLoaded(kind, message, html, text) { if (message === test.pendingId) test.quote = text }
    }
    Connections {
        target: test.Window.window
        function onFrameSwapped() {
            if (!test.sampling) return
            test.frames++
            if (test.hostOf(test.reply) !== test.card()?.card || !test.card().card.replying) test.away++
        }
    }
    Item {
        width: 1280
        height: 800
        AppShell { id: shell; anchors.fill: parent }
    }

    StepDriver {
        id: driver
        timeout: 15000
        steps: [
            { what: "the demo thread opens", until: () => shell.thread?.subject === test.subject && shell.messages.length === 3 && stack.newestCard?.pageReady,
              then: () => {
                  composeFile.setValue("undoSend", 0)
                  key(Qt.Key_R)
              } },
            { what: "R opens the box", until: () => compose.replying && reply.editor.activeFocus,
              then: () => {
                  type("Booked the car for 9.")
                  key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "the reply leaves; the bar answers it",
              until: () => sends.records[0]?.shown === "delivered" && stack.outgoingCards[0]?.visible && stack.outgoingCards[0].pageReady && replyBar()?.visible,
              then: () => {
                  test.outbox = sends.records[0].outbox
                  check(replyBar().name === "Lina", "the bar names your first recipient, got " + replyBar().name)
                  // With the focus on the page, not in a card: R answers the newest message.
                  shell.readerPane.flickable.forceActiveFocus()
                  check(stack.keyTarget() === test.pendingId, "R answers your message, got " + stack.keyTarget())
                  focusCard()
                  key(Qt.Key_I)
              } },
            { what: "I shows the card's own details", until: () => card().detailsShown && card().card.details !== null,
              then: () => {
                  key(Qt.Key_I)
                  check(!card().detailsShown, "I hides them again")
                  click(find(card().card, i => i.text === "More actions" && i.clicked !== undefined))
              } },
            { what: "More: the card's own menu before the copy", until: () => card().menu.opened,
              then: () => {
                  const items = Array.from({ length: card().menu.count }, (_, i) => card().menu.itemAt(i)).filter(i => i.visible && i.text)
                  check(items.map(i => i.text).join() === "Forward,Show details,Copy message ID", "Forward, details and the Message-ID, got " + items.map(i => i.text).join())
                  click(items.find(i => i.text === "Copy message ID"))
              } },
            { what: "its Message-ID is copied", until: () => !card().menu.visible && compose.toast.visible && compose.toast.message === "Message ID copied.",
              then: () => {
                  compose.toast.close()
                  focusCard()
                  key(Qt.Key_R)
              } },
            { what: "R in the card opens the box there, to your To, quoting your text",
              until: () => compose.replying && compose.replyMessage === test.pendingId && hostOf(reply) === card().card && test.quote !== "",
              then: () => {
                  check(compose.replyState.recipients.map(r => r.name).join() === "Lina Haddad",
                        "the reply goes to your To, got " + JSON.stringify(compose.replyState.recipients))
                  check(test.quote.includes("Booked the car for 9."), "it quotes your text, got " + test.quote)
                  check(!replyBar().enabled, "the bar waits while the box is open")
                  type("See you at 9.")
                  test.sampling = true
                  MailService.retry()
              } },
            { what: "the copy syncs while the box is open: the reply takes the copy's id",
              until: () => sends.copyOf(sends.records[0]) >= 0 && compose.replyMessage === sends.copyOf(sends.records[0]),
              then: () => {
                  test.sampling = false
                  test.copyId = sends.copyOf(sends.records[0])
                  check(test.away === 0, "the box stayed in the card: " + test.away + " frames of " + test.frames + " not")
                  check(card().target === test.copyId, "the card acts on the copy")
                  check(compose.replyState.message === test.copyId, "the composition answers the copy")
                  key(Qt.Key_Escape)
              } },
            { what: "Esc leaves a draft line in the card", until: () => !compose.replying && stack.replyLine?.message === test.copyId && card().card.reply === stack.draftLine,
              then: () => {
                  compose.discardLine()
                  click(find(card().card, i => i.text === "More actions" && i.clicked !== undefined))
              } },
            { what: "More: the copy's own menu", until: () => shell.readerActions.menu.opened,
              then: () => {
                  check(!card().menu.visible, "not the card's own menu")
                  shell.readerActions.menu.close()
              } },
            { what: "the bar answers the copy", until: () => !compose.replying && stack.replyLine === null && replyBar()?.enabled,
              then: () => {
                  check(replyBar().name === "Lina", "the same name after the copy, got " + replyBar().name)
                  shell.readerPane.flickable.forceActiveFocus()
                  check(stack.keyTarget() === test.copyId, "R answers the copy, got " + stack.keyTarget())
                  stack.revealItem(replyBar())
                  compose.toast.close()
              } },
            { what: "the bar in view", until: () => !compose.toast.visible, then: () => click(replyBar()) },
            { what: "the bar's Reply opens the box in the card", until: () => compose.replying && compose.replyMessage === test.copyId && hostOf(reply) === card().card,
              then: () => reply.discardClicked() },
            { what: "the box is closed", until: () => !compose.replying && stack.replyLine === null && card().card.replySpace === 0,
              then: () => {
                  focusCard()
                  key(Qt.Key_R, Qt.ShiftModifier)
              } },
            { what: "Shift R in the card answers the copy", until: () => compose.replying && compose.replyMessage === test.copyId,
              then: () => {
                  check(["reply", "replyAll"].includes(compose.replyState.kind), "a reply, got " + compose.replyState.kind)
                  reply.discardClicked()
              } },
            { what: "the box is closed again", until: () => !compose.replying && card().card.replySpace === 0,
              then: () => {
                  focusCard()
                  key(Qt.Key_F)
              } },
            { what: "F forwards the copy, in its card", until: () => compose.replying && compose.replyState.kind === "forward",
              then: () => {
                  check(compose.replyMessage === test.copyId && hostOf(reply) === card().card, "it forwards the copy, got " + compose.replyMessage)
                  reply.discardClicked()
              } },
            { what: "the box closes", until: () => !compose.replying && card().card.replySpace === 0 }
        ]
    }
}
