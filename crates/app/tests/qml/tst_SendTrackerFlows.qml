import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. The demo's sends through the real composers, keys and Outbox:
// a reply and a new message sent in one step are two sends and two Outbox rows; a double Ctrl
// Enter is one send, and text typed after it is not in it; a double Send later is one scheduled
// row with its clock toast and no error; Z before the ack gives the box back with its text, never
// folded; Esc in the box before the ack leaves no draft line with the sent text; J before the ack
// gives the countdown and no draft line; Delete draft in the Outbox reader discards it with
// "Draft discarded"; with Undo send off a reply goes into its card, which keeps its record; when
// its Account goes, a send's record goes.
// A key click lets Qt deliver what waits, the ack too: a case that acts before the ack starts the
// send with the function that Ctrl Enter calls (InlineReply.send), in the same turn as its key.
Item {
    id: test
    readonly property bool busy: driver.busy
    // The host's own limit: the steps wait for several sends.
    readonly property int timeout: 60000

    readonly property var compose: shell.compose
    readonly property var sends: compose.sends
    readonly property var sheet: compose.sheet
    readonly property var reply: compose.replyEditor
    readonly property var toast: compose.toast
    readonly property var rows: JSON.parse(Composer.outboxJson)
    readonly property var waiting: rows.filter(m => !m.scheduled)
    readonly property var scheduled: rows.filter(m => m.scheduled)
    readonly property string subject: "Flight change for Friday"

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    function click(item) {
        check(!!item, "a control to click")
        if (item) events.mouseClick(item, item.width / 2, item.height / 2, Qt.LeftButton, Qt.NoModifier, -1)
    }
    function control(item, text) {
        for (const c of item.children) {
            if (!c.visible || c.opacity === 0) continue
            if (c.text === text && c.clicked !== undefined) return c
            const found = control(c, text)
            if (found) return found
        }
        return null
    }
    function menuItem(name) {
        const m = reply.sendButton.menu
        for (let i = 0; i < m.count; i++)
            if (m.itemAt(i).objectName === name) return m.itemAt(i)
        return null
    }
    function text() { return reply.editor.content().text }
    function threadOpen() { return shell.thread?.subject === test.subject && compose.message >= 0 }
    // Nothing waits, nothing shows: the next case starts clean. A discarded reply's draft has left the
    // drafts list, or R would open it; no toast waits behind one that closes. A reply that left keeps
    // its record while its card may show.
    function settled() { return test.sends.records.every(r => r.phase === "sent" && r.shown === "delivered") }
    function clean() { return !compose.replying && !sheet.visible && test.waiting.length === 0 && test.scheduled.length === 0
                              && test.settled() && compose.storedReply === null
                              && compose.waitingToast === null && !compose.toastClosing }

    // The window close that a quit question guards: the real window never closes from here.
    QtObject {
        id: fakeWindow
        signal closing(var close)
        function close() {}
    }
    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Item {
        width: 1280
        height: 800
        AppShell { id: shell; anchors.fill: parent; Component.onCompleted: sidebarExpanded = true }
    }
    Component.onCompleted: shell.compose.window = fakeWindow

    // What the sends did: the most records at once, refusals, the keys that left their composer.
    property int most: 0
    property int refusals: 0
    property var detached: []
    property var released: []
    property string outboxText
    Connections {
        target: test.sends
        function onRecordsChanged() {
            test.most = Math.max(test.most, test.sends.records.length)
            for (const r of test.sends.records)
                if (r.detached && !test.detached.includes(r.key)) test.detached = test.detached.concat([r.key])
        }
        function onReleased(record) { test.released = test.released.concat([record]) }
    }
    Connections {
        target: Composer
        function onRefused(key, text) { test.refusals++ }
        function onOutboxRead(outbox, json) { test.outboxText = json }
    }
    property real key0: -1
    property real firstThread: -1
    property real outbox0: -1
    property real sheetOutbox: -1

    StepDriver {
        id: driver
        timeout: 8000
        steps: [
            { what: "the demo thread opens", until: () => test.threadOpen() && JSON.parse(MailService.accountsJson).length > 0,
              then: () => {
                  test.firstThread = shell.currentThread
                  composeFile.setValue("undoSend", 10)
                  test.key(Qt.Key_R)
              } },
            { what: "a reply", until: () => compose.replying && reply.editor.activeFocus, then: () => {
                test.type("Both at once.")
                compose.newMessageTo("lina@example.com")
            } },
            { what: "and the sheet over it", until: () => sheet.opened && compose.replying, then: () => {
                sheet.subject = "Sheet at once"
                sheet.bodyEditor.insert(0, "From the sheet.")
                sheet.bodyEditor.forceActiveFocus()
                test.most = 0
                // The reply's Send as its Ctrl Enter calls it, and the sheet's Ctrl Enter, in one turn.
                reply.send()
                test.key(Qt.Key_Return, Qt.ControlModifier)
                test.check(test.sends.records.length === 2, "two sends at once, got " + test.sends.records.length)
            } },
            { what: "both reach the Outbox", until: () => test.waiting.length === 2 && !sheet.visible && !compose.replying, then: () => {
                test.check(test.most === 2 && test.refusals === 0, "two records and no refusal, got " + test.most + ", " + test.refusals)
                test.check(test.sends.records.every(r => r.outbox >= 0 && r.slot === compose), "both linked, in the app's toast")
                // The reply first: it opens in its thread only while the sheet is closed. Each
                // composer has its send back as soon as the engine answers, so the sheet's Undo
                // waits for the reply.
                const replied = test.waiting.find(m => m.subject.startsWith("Re: "))
                test.sheetOutbox = test.waiting.find(m => m !== replied).id
                compose.undo(replied.id)
            } },
            { what: "the reply comes back", until: () => compose.replying, then: () => compose.undo(test.sheetOutbox) },
            { what: "both come back", until: () => test.waiting.length === 0 && compose.replying && sheet.opened && test.sends.records.length === 0,
              then: () => {
                  test.check(test.text().startsWith("Both at once."), "the reply's text, got " + test.text())
                  sheet.discardClicked()
                  reply.discardClicked()
              } },
            { what: "a double Ctrl Enter", until: () => test.clean() && test.threadOpen(), then: () => {
                test.toast.close()
                test.key(Qt.Key_R)
            } },
            { what: "a reply to send twice", until: () => compose.replying && reply.editor.activeFocus && !test.toast.visible, then: () => {
                test.type("Twice.")
                test.key0 = compose.replyState.key
                // Ctrl Enter twice before the ack, and text typed after Send.
                reply.send()
                reply.editor.insert(reply.editor.length, " Later.")
                reply.send()
                test.check(test.sends.records.length === 1, "one send, got " + test.sends.records.length)
            } },
            { what: "one Outbox row", until: () => test.waiting.length === 1 && !compose.replying, then: () => {
                test.outbox0 = test.waiting[0].id
                Composer.readOutbox(test.outbox0)
            } },
            { what: "it holds the text as sent", until: () => test.outboxText !== "" && driver.waited >= 600, then: () => {
                const sent = JSON.parse(test.outboxText)
                test.check(sent.text.includes("Twice.") && !sent.text.includes("Later."), "the sent text, got " + sent.text)
                test.check(test.waiting.length === 1 && test.refusals === 0 && !(test.toast.visible && test.toast.error),
                           "one row, no refusal, no error; got " + test.waiting.length + " rows, " + test.refusals + " refusals")
                test.check(test.sends.records.length === 1 && test.sends.records[0].key === test.key0, "one record")
                test.key(Qt.Key_Z)
            } },
            { what: "Z brings it back as sent", until: () => compose.replying && test.waiting.length === 0 && test.sends.records.length === 0,
              then: () => {
                  test.check(test.text().startsWith("Twice.") && !test.text().includes("Later."), "the composition as sent, got " + test.text())
                  reply.discardClicked()
              } },
            { what: "a double Send later", until: () => test.clean(), then: () => {
                test.toast.close()
                test.key(Qt.Key_R)
            } },
            { what: "a reply to schedule", until: () => compose.replying && reply.editor.activeFocus && !test.toast.visible, then: () => {
                test.type("Later twice.")
                test.key(Qt.Key_L, Qt.ControlModifier | Qt.ShiftModifier)
            } },
            { what: "the send menu", until: () => reply.sendButton.menu.opened, then: () => {
                // "Tomorrow morning" twice before the ack.
                const when = test.menuItem("sendLater:tomorrow").preset.when
                reply.send(when)
                reply.send(when)
                test.check(test.sends.records.length === 1 && test.sends.records[0].mode === "later", "one Send later")
                reply.sendButton.menu.close()
            } },
            { what: "one scheduled row and its clock toast", until: () => test.scheduled.length === 1 && test.toast.visible && !compose.replying,
              then: () => test.check(test.toast.message.startsWith("Hyperbox sends it") && test.toast.action === "Undo",
                                     "the clock toast, got " + test.toast.message) },
            { what: "nothing more comes", until: () => driver.waited >= 600, then: () => {
                test.check(test.scheduled.length === 1 && test.refusals === 0 && !test.toast.error,
                           "one scheduled row, no error; got " + test.scheduled.length + " rows, " + test.refusals + " refusals")
                test.key(Qt.Key_Z)
            } },
            { what: "Z takes the scheduled reply back", until: () => compose.replying && test.scheduled.length === 0 && test.sends.records.length === 0,
              then: () => reply.discardClicked() },
            { what: "Z before the ack", until: () => test.clean(), then: () => {
                test.toast.close()
                test.key(Qt.Key_R)
            } },
            { what: "a reply to take back at once", until: () => compose.replying && reply.editor.activeFocus && !test.toast.visible, then: () => {
                test.type("Take it back.")
                test.key0 = compose.replyState.key
                reply.send()
                test.key(Qt.Key_Z)
                test.check(test.sends.records[0]?.undoing === "z", "Z took it back before the ack")
            } },
            { what: "the box is the person's again", until: () => test.sends.records.length === 0 && reply.editor.activeFocus, then: () => {
                test.check(compose.replying && compose.replyState.key === test.key0 && test.text().startsWith("Take it back."),
                           "the same composition, got " + test.text())
                test.check(!test.detached.includes(test.key0), "it never left its composer")
                test.check(test.waiting.length === 0 && !test.toast.visible, "no countdown")
                reply.discardClicked()
            } },
            { what: "Esc before the ack", until: () => test.clean(), then: () => {
                test.toast.close()
                test.key(Qt.Key_R)
            } },
            { what: "a reply, then Esc in its box", until: () => compose.replying && reply.editor.activeFocus && !test.toast.visible, then: () => {
                test.type("Keep going.")
                reply.send()
                // Back in the box, the person closes it.
                reply.editor.forceActiveFocus()
                test.key(Qt.Key_Escape)
            } },
            { what: "the countdown, and no draft line with the sent text", until: () => test.toast.visible && test.toast.countdown && test.waiting.length === 1,
              then: () => {
                  test.check(!compose.replying && compose.replyLine === null && compose.closedReply === null,
                             "no draft line, got " + JSON.stringify(compose.replyLine))
                  test.key(Qt.Key_Z)
              } },
            { what: "Z gives the box back", until: () => compose.replying && test.waiting.length === 0 && test.sends.records.length === 0,
              then: () => reply.discardClicked() },
            { what: "J before the ack", until: () => test.clean(), then: () => {
                test.toast.close()
                test.key(Qt.Key_R)
            } },
            { what: "a reply, then J", until: () => compose.replying && reply.editor.activeFocus && !test.toast.visible, then: () => {
                test.type("Move on.")
                reply.send()
                test.key(Qt.Key_J)
            } },
            { what: "the countdown shows in the next thread", until: () => test.toast.visible && test.toast.countdown && test.waiting.length === 1,
              then: () => {
                  test.check(shell.currentThread !== test.firstThread, "J went on")
                  test.check(!compose.replying && compose.replyLine === null && compose.closedReply === null, "no draft line")
                  test.key(Qt.Key_Z)
              } },
            { what: "Z opens it in the sheet: its thread is not open", until: () => sheet.opened && test.waiting.length === 0,
              then: () => {
                  test.check(sheet.bodyEditor.getText(0, sheet.bodyEditor.length).startsWith("Move on."), "the text is back")
                  sheet.discardClicked()
              } },
            { what: "K goes back", until: () => test.clean(), then: () => {
                test.toast.close()
                test.key(Qt.Key_K)
                composeFile.setValue("undoSend", 0)
            } },
            { what: "Undo send off", until: () => test.threadOpen() && !test.toast.visible && test.clean(), then: () => test.key(Qt.Key_R) },
            { what: "a reply that leaves at once", until: () => compose.replying && reply.editor.activeFocus, then: () => {
                test.type("Right away.")
                test.released = []
                test.key(Qt.Key_Return, Qt.ControlModifier)
            } },
            { what: "it goes into its card, which keeps its record",
              until: () => !compose.replying && test.waiting.length === 0
                           && test.sends.records.some(r => r.undoMs === 0 && r.phase === "sent" && r.shown === "delivered"),
              then: () => {
                  test.check(test.released.length === 0 && shell.messageStack.outgoingCards.length === 1,
                             "its card keeps it: " + test.released.length + " released, " + shell.messageStack.outgoingCards.length + " cards")
                  test.check(!(test.toast.visible && test.toast.action === "Undo"), "no pill offers Undo, got " + test.toast.message)
                  composeFile.setValue("undoSend", 10)
                  test.toast.close()
              } },
            { what: "a new message to delete from the Outbox", until: () => test.clean() && !test.toast.visible,
              then: () => compose.newMessageTo("lina@example.com") },
            { what: "the sheet", until: () => sheet.opened, then: () => {
                sheet.subject = "Delete me"
                sheet.bodyEditor.insert(0, "Not this one.")
                sheet.bodyEditor.forceActiveFocus()
                test.key(Qt.Key_Return, Qt.ControlModifier)
            } },
            { what: "it counts down", until: () => test.waiting.length === 1 && test.toast.visible && test.toast.countdown, then: () => {
                shell.go(-1, "outbox", "")
            } },
            // The sheet's exit is over: its modal layer takes clicks while it fades.
            { what: "the Outbox reader shows it", until: () => shell.outboxView && shell.outboxReader.message?.id === test.waiting[0]?.id
                                                                && shell.outboxReader.body !== null && !sheet.visible,
              then: () => test.click(test.control(shell.outboxReader, "Delete draft")) },
            { what: "Delete draft discards it", until: () => test.toast.visible && test.toast.message === "Draft discarded" && test.waiting.length === 0,
              then: () => {
                  test.check(test.settled() && !sheet.visible, "no record, no composer")
                  test.toast.close()
              } },
            { what: "a send whose Account goes", until: () => !test.toast.visible, then: () => compose.newMessageTo("lina@example.com") },
            { what: "its sheet", until: () => sheet.opened, then: () => {
                sheet.subject = "Account goes"
                sheet.bodyEditor.insert(0, "Gone with it.")
                sheet.bodyEditor.forceActiveFocus()
                test.released = []
                test.key(Qt.Key_Return, Qt.ControlModifier)
            } },
            { what: "it counts down", until: () => test.waiting.length === 1 && test.toast.visible && test.toast.countdown, then: () => {
                MailService.removeAccount(test.sends.records.find(r => r.phase === "pending").account)
            } },
            { what: "its record goes, and its countdown closes",
              until: () => test.released.some(r => r.state.subject === "Account goes")
                           && !test.sends.records.some(r => r.state.subject === "Account goes") && !(test.toast.visible && test.toast.counting),
              then: () => {
                  const gone = test.released.find(r => r.state.subject === "Account goes")
                  test.check(gone.phase === "undone" && test.sends.target(gone) === "removed", "removed, got " + gone.phase)
              } },
            { what: "the toast is closed", then: () => test.toast.close() },
            { what: "closed", until: () => !test.toast.visible },
        ]
    }
}
