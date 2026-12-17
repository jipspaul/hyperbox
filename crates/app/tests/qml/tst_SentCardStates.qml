// env: HYPERBOX_DEMO_STATE=send-reject
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. A reply whose recipient the server refuses for good
// (send-reject): its card says Not sent, with the failed light, the list row's alert and a note
// that names the refused address, with Try again and Edit. Try again sends it again, and it fails
// again. The other states come from what the engine says of the send and of its account, given
// to the tracker as the engine would give them: offline (Queued, the slow light), a try that
// failed (Retrying), a sign-in that expired (Sign in opens the account), a submission that waits
// for an approval (Open account) or that the server blocks (Try again asks the account again).
// Each note fades in once and is an alert. Edit gives the reply back to its box, and the card
// goes.
Item {
    id: test
    readonly property bool busy: driver.busy
    readonly property int timeout: 80000

    readonly property var compose: shell.compose
    readonly property var sends: compose.sends
    readonly property var stack: shell.messageStack
    readonly property var reply: compose.replyEditor
    readonly property string subject: "Flight change for Friday"

    property real thread: -1
    property real outbox: -1
    property real account: -1
    property var states: []
    property real asked: -1
    property var fixed: null
    property bool retried: false
    property var announced: []

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    function click(item) {
        check(!!item && item.visible && item.enabled, "a control to click")
        if (item) events.mouseClick(item, item.width / 2, item.height / 2, Qt.LeftButton, Qt.NoModifier, -1)
    }
    // The note's controls in the reader's view, as a person scrolls to them, with no toast over
    // them; the click waits for the next step, after the layout.
    function reveal() {
        stack.revealItem(note())
        compose.toast.close()
    }
    function control(item, text) {
        for (const c of item.children) {
            if (!c.visible) continue
            if (c.text === text && c.clicked !== undefined) return c
            const found = control(c, text)
            if (found) return found
        }
        return null
    }
    function record() { return sends.recordOf(test.outbox) }
    function card() { return stack.outgoingCard(test.outbox) }
    function note() { return card()?.noteItem ?? null }
    function row() { return sends.rowStatus[test.thread]?.status ?? "" }
    function at(status, edge) { return card()?.status === status && card()?.edge === edge }
    // The note at rest: faded in, saying `words`.
    function noting(words) { return note() !== null && note().opacity === 1 && note().text.includes(words) }

    // What the engine would say: the send's row and its account's state.
    function give(rowFields, accountFields) {
        sends.rows = compose.outbox.map(r => r.id === test.outbox ? Object.assign({}, r, rowFields) : r)
        sends.accountStates = JSON.parse(MailService.accountStatesJson).map(s => s.id === test.account ? Object.assign({}, s, accountFields) : s)
    }
    function release() {
        sends.rows = Qt.binding(() => compose.outbox)
        sends.accountStates = Qt.binding(() => JSON.parse(MailService.accountStatesJson))
    }

    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Connections {
        target: shell
        function onOpenAccountSettings(account) { test.asked = account }
    }
    Connections {
        target: MailService
        function onFixFinished(account, state, text) { test.fixed = { account, state } }
    }
    Connections {
        target: Composer
        function onOutboxJsonChanged() {
            const row = JSON.parse(Composer.outboxJson).find(r => r.id === test.outbox)
            if (row && row.state !== "failed") test.retried = true
        }
    }
    Connections {
        target: test.note()
        function onAnnounced(text) { test.announced = test.announced.concat([text]) }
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
                  test.thread = shell.currentThread
                  composeFile.setValue("undoSend", 0)
                  key(Qt.Key_R)
              } },
            { what: "R opens the box", until: () => compose.replying && reply.editor.activeFocus,
              then: () => {
                  type("Booked the car for 9.")
                  key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "the server refuses the recipient: Not sent, the failed light, the note and the row's alert",
              until: () => sends.records.length === 1 && sends.records[0].phase === "failed" && stack.outgoingCards.length === 1
                  && stack.outgoingCards[0].status === "failed" && stack.outgoingCards[0].noteItem?.opacity === 1
                  && stack.outgoingCards[0].edge === "failed" && compose.stage.idle,
              then: () => {
                  test.outbox = sends.records[0].outbox
                  test.account = sends.records[0].account
                  check(at("failed", "failed"), "Not sent with the failed light, got " + card().status + " and " + card().edge)
                  check(row() === "notSent", "the row's alert, got " + row())
                  check(card().banner.kind === "recipient", "a refused recipient, got " + JSON.stringify(card().banner))
                  check(note().tint && note().Accessible.role === Accessible.AlertMessage, "the note is a tint and an alert")
                  check(note().text.startsWith("Gmail could not deliver to ") && note().text.endsWith("Hyperbox kept the message in the Outbox."),
                        "the note names the refused address, got " + note().text)
                  check(note().action === "Try again" && note().secondaryAction === "Edit", "Try again and Edit, got " + note().action + ", " + note().secondaryAction)
                  reveal()
              } },
            { what: "Try again", until: () => !compose.toast.visible, then: () => {
                  test.retried = false
                  click(note().actionItem)
              } },
            { what: "Try again sends it again, and it fails again", until: () => test.retried && record()?.phase === "failed" && at("failed", "failed"),
              then: () => give({ state: "queued", failure: null, reason: "" }, { state: "offline" }) },
            { what: "offline: Queued, with the slow light and no note", until: () => at("queued", "queued") && note() === null,
              then: () => {
                  check(card().banner === null, "no note while it waits")
                  check(row() === "queued", "the row's clock, got " + row())
                  give({ state: "sending", failure: null, reason: "" }, { state: "idle" })
              } },
            { what: "it goes out again", until: () => at("sending", "sending"),
              then: () => give({ state: "queued", failure: null, reason: "" }, { state: "idle" }) },
            { what: "a try that failed: Retrying, with the light", until: () => at("retrying", "sending"),
              then: () => {
                  check(record().attempts >= 1, "a try is counted, got " + record().attempts)
                  give({ state: "queued", failure: null, reason: "" }, { state: "signIn" })
              } },
            { what: "a sign-in that expired: Not sent, and Sign in", until: () => at("failed", "failed") && noting("signed you out"),
              then: () => {
                  check(note().text === "Gmail signed you out. Sign in and Hyperbox sends it.", "the sign-in note, got " + note().text)
                  check(note().action === "Sign in", "Sign in, got " + note().action)
                  check(test.announced.includes(note().text), "the note is announced")
                  reveal()
              } },
            { what: "Sign in", until: () => !compose.toast.visible, then: () => click(note().actionItem) },
            { what: "Sign in opens the account", until: () => test.asked === test.account,
              then: () => {
                  test.asked = -1
                  give({ state: "queued", failure: null, reason: "" }, { state: "blocked", blocked: { submit: { reason: "adminConsent", help: null } } })
              } },
            { what: "a submission that waits for an approval: Open account", until: () => noting("approve it"),
              then: () => {
                  check(note().action === "Open account", "Open account, got " + note().action)
                  reveal()
              } },
            { what: "Open account", until: () => !compose.toast.visible, then: () => click(note().actionItem) },
            { what: "Open account opens the account", until: () => test.asked === test.account,
              then: () => {
                  test.fixed = null
                  give({ state: "queued", failure: null, reason: "" }, { state: "blocked", blocked: { submit: { reason: "smtpAuthOff", help: null } } })
              } },
            { what: "a submission that the server blocks: Try again", until: () => noting("does not take mail") && note().action === "Try again",
              then: () => reveal() },
            { what: "Try again on the account", until: () => !compose.toast.visible, then: () => click(note().actionItem) },
            { what: "Try again asks the account again", until: () => test.fixed?.account === test.account,
              then: () => release() },
            { what: "the engine's state again", until: () => record()?.phase === "failed" && noting("could not deliver"),
              then: () => reveal() },
            { what: "Edit", until: () => !compose.toast.visible, then: () => click(control(note(), "Edit")) },
            { what: "Edit gives the reply back to its box, and the card goes",
              until: () => compose.replying && reply.editor.activeFocus && sends.records.length === 0 && stack.outgoingCards.length === 0,
              then: () => {
                  check(reply.editor.content().text === "Booked the car for 9.", "the text is back, got " + reply.editor.content().text)
                  check(JSON.parse(Composer.outboxJson).length === 0, "the Outbox is empty")
                  check(row() === "", "the row has no send status, got " + row())
              } }
        ]
    }
}
