import QtCore
import QtQuick
import QtTest
import QtQuick.Templates as T
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Every state of the SendStates artboards on the real window (Main.qml) in the demo, walked with
// real keys and clicks on the controls a person uses. The out file's name picks the walk, the
// theme and the window size; each state is saved beside it as <state>-<theme>-<w>x<h>.png (the
// artboard's name where one exists), followed by a line that says what each send is ("frame …")
// and what LayoutAudit finds wrong ("layout: …"). Each run takes its own TMPDIR (the capture's
// settings live there), the demo stage of its walk, and the wall clock for its animations, so a
// moment of a motion is saved at its real time:
//   TMPDIR=$(mktemp -d) HYPERBOX_DEMO_STATE=send-slow QSG_USE_SIMPLE_ANIMATION_DRIVER=1 \
//       hyperbox-capture file://$PWD/crates/app/tests/capture/SendStates.qml <dir>/reply-dark-1280x800.png 1280 800 dark
// The window walk runs on Qt's own clock: on the wall clock driver, the steps' timer ticks only
// when a window draws, and the compose window in front starves it.
// The walks, with their stages:
// - reply (send-slow): a reply's undo window, sending, the seal, Sent, the time with the reply
//   bar; Reply all on your own card, a second reply, and a third to it while the server takes the
//   second (the third's pill over the second's card).
// - undo (none): a box that never sent, the box before Send, the countdown, Undo 230 ms after its
//   click, and the box back.
// - quit (none): a new message's countdown, held by the quit question, and its Cancel.
// - pill (send-slow): a new message's undo window, sending, the seal, Sent with View, and View
//   (Sent with its skeleton row: no copy comes in this stage).
// - view (send-copy-late): View on the Sent pill, before the copy is listed and once it is.
// - off (send-slow, Undo send off): the direct rise 230 ms in, its landing, a new message's pill.
// - busy (send-busy): an overdue pill or a Retrying card, as the first refused try shows.
// - offline (send-offline): a queued reply, then a new message's queued pill.
// - signin, blocked (send-signin, send-blocked): the reply's note, and its fix (the account's
//   settings).
// - reject (send-reject): the reply's note, the Outbox's count, Try again, Edit, then a new
//   message's error pill and its Open Outbox.
// - window (send-reject): a compose window's countdown, its error pill, and Edit.
// - compact (none, 640 wide): a reply's countdown on the reader page, then a new message's Sent
//   pill over the list.
// - reduced (send-slow, reduced motion): the undo window and a sending reply.
// - capped (send-offline): another window takes the activation, and the queued light rests.
// A moment of a motion (the seal, Sent, the direct rise, Undo's press) is saved at its time from
// the motion's start; every other state once its motion has ended.
Item {
    id: test
    readonly property bool busy: true
    // The host's own limit: a walk waits for several countdowns and sends.
    readonly property int timeout: 200000
    readonly property var args: Qt.application.arguments.filter(a => !a.startsWith("-qmljsdebugger="))
    readonly property string out: args[2]
    readonly property string dir: out.slice(0, out.lastIndexOf("/") + 1)
    readonly property var parts: out.split("/").pop().replace(/\.png$/, "").match(/^(\w+)-(dark|light)-(\d+)x(\d+)$/)
    readonly property string walk: parts[1]
    readonly property string theme: parts[2]
    readonly property int windowWidth: Number(parts[3])
    readonly property int windowHeight: Number(parts[4])
    readonly property string suffix: "-" + theme + "-" + windowWidth + "x" + windowHeight

    // Main reads these at start. A Settings property is written later, on a timer: setValue()
    // writes at once. The sidebar is folded, as on the artboards.
    Settings { id: look; location: AppInfo.settingsFile; category: "appearance" }
    Settings { id: placement; location: AppInfo.settingsFile; category: "window" }
    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Component.onCompleted: {
        look.setValue("mode", test.theme)
        look.setValue("theme", "hyperbox")
        look.setValue("motion", test.walk === "reduced" ? "reduced" : "full")
        placement.setValue("normalBounds", Qt.rect(0, 0, test.windowWidth, test.windowHeight))
        placement.setValue("maximized", false)
        placement.setValue("sidebarExpanded", false)
        composeFile.setValue("undoSend", test.walk === "off" ? 0 : 5)
        look.sync()
        loader.active = true
    }
    Loader { id: loader; active: false; sourceComponent: Main { width: test.windowWidth; height: test.windowHeight } }
    readonly property var main: loader.item
    TestEvent { id: input }
    LayoutAudit { id: audit }
    Component { id: probeMaker; Item { readonly property var overlay: T.Overlay.overlay } }
    // Another app's window: the offscreen platform moves the activation only to a top-level
    // window with no transient parent.
    Window { id: other; transientParent: null; width: 240; height: 120; visible: false; color: "black" }

    // Found once, in a step: a binding that walks the tree runs again on every change of it.
    property var shell: null
    property var flow: null
    readonly property var reply: flow?.replyEditor ?? null
    readonly property var toast: flow?.toast ?? null
    readonly property var sheet: flow?.sheet ?? null
    readonly property var sends: flow?.sends ?? null
    readonly property var stage: flow?.stage ?? null
    readonly property var stack: shell?.messageStack ?? null
    property var window: null
    property var saved: []
    // The sends of the walk by name ("first", "second" …): their record keys.
    property var keys: ({})
    property var before: null
    property real clickAt: 0
    property bool ending: false

    // When each step of the stage and its parts began and ended, by "<key>/<step>": the moments
    // of a motion are timed from there.
    property var started: ({})
    property var landedAt: ({})
    property var playing: ({})
    Connections {
        target: test.stage
        function onRunningChanged() { test.noteSteps() }
    }
    function noteSteps() {
        const now = Date.now()
        const plays = test.stage.plays
        for (const k of Object.keys(plays)) {
            const step = plays[k].step
            const was = test.playing[k] ?? ""
            if (step === was) continue
            if (was && test.landedAt[k + "/" + was] === undefined) test.landedAt[k + "/" + was] = now
            if (step && test.started[k + "/" + step] === undefined) test.started[k + "/" + step] = now
            test.playing[k] = step
        }
    }
    function startOf(name, step) { return test.started[test.keys[name] + "/" + step] }
    function endOf(name, step) { return test.landedAt[test.keys[name] + "/" + step] }

    function find(item, match) {
        if (!item || !item.visible) return null
        if (match(item)) return item
        for (const c of item.children ?? []) {
            const hit = find(c, match)
            if (hit) return hit
        }
        return null
    }
    function control(item, text) { return find(item, i => i.clicked !== undefined && i.text === text && i.enabled) }
    function key(k, modifiers) { input.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) input.keyClickChar(c, Qt.NoModifier, -1) }
    function click(item) {
        if (!item) throw new Error("nothing to click")
        input.mouseClick(item, item.width / 2, item.height / 2, Qt.LeftButton, Qt.NoModifier, -1)
    }
    // The pointer rests where it holds nothing: the window's bottom right corner.
    function rest() { input.mouseMove(test.main.contentItem, test.main.width - 6, test.main.height - 6, -1, Qt.NoButton, Qt.NoModifier) }

    function record(name) { return test.keys[name] === undefined ? null : test.sends.recordFor(test.keys[name]) }
    function newestKey() {
        const live = test.sends.records.filter(r => r.mode === "now")
        return live.length ? live[live.length - 1].key : null
    }
    function targetOf(name) { const r = test.record(name); return r ? test.sends.target(r) : "gone" }
    function cardOf(name) {
        const r = test.record(name)
        return r && r.outbox >= 0 ? test.stack.outgoingCard(r.outbox) : null
    }
    function idle() { return test.stage.idle }
    function edgeIn(item) { return item ? test.find(item, i => i instanceof SendEdge) : null }

    // No popup is on its way in or out.
    function settled() {
        const done = p => !p.visible || p.opened
        return done(test.toast) && done(test.sheet) && done(test.flow.quitDialog) && !test.flow.toastClosing
            && (!test.window || done(test.window.toast))
    }
    // `ok` held for `hold` ms: the motion it started had time to end, and what reacts to it did.
    property real since: 0
    function stable(ok, hold) {
        if (!ok) {
            test.since = 0
            return false
        }
        if (!test.since) test.since = Date.now()
        return Date.now() - test.since >= (hold ?? 450)
    }
    // What each send is, and what shows of it.
    function describe() {
        const sends = test.sends.records.map(r => {
            const card = r.outbox >= 0 ? test.stack.outgoingCard(r.outbox) : null
            return r.key + " " + r.phase + "/" + r.shown + "→" + test.sends.target(r)
                + (r.presented ? " (" + r.presented + ")" : "") + (card ? " card " + card.status + " edge " + card.edge
                + (card.banner ? " note " + card.banner.kind : "") : "")
        }).join("; ")
        const t = test.toast
        const pill = t.visible ? "“" + t.message + "”" + (t.counting ? " " + t.secondsLeft + "s" : "") + (t.edge ? " edge " + t.edge : "")
            + (t.actionItem.visible ? " [" + t.actionItem.text + "]" : "") : "closed"
        const win = test.window?.toast?.visible ? ", window pill “" + test.window.toast.message + "”" : ""
        const e = test.flow.replying ? test.reply.editor : null
        const box = e ? "; the box's caret at " + e.cursorPosition + " of " + e.length + " (x " + Math.round(e.cursorRectangle.x) + ")" : ""
        const f = test.shell.readerPane.flickable
        const reader = "; reader at " + Math.round(f.contentY) + " of " + Math.round(f.contentHeight - f.height) + (f.atYEnd ? " (its end)" : "") + box
        return "sends: " + (sends || "none") + "; pill " + pill + win + "; stage " + (test.stage.idle ? "idle" : "running " + test.stage.running) + reader
    }
    // What a frame that waits too long sees.
    function why(name) {
        const popup = p => p ? (p.visible ? (p.opened ? "open" : "moving") : "closed") : "none"
        const w = test.window?.toast
        console.warn(name + ": still waiting; " + test.describe() + "; popups: pill " + popup(test.toast) + ", sheet " + popup(test.sheet)
                     + ", quit " + popup(test.flow.quitDialog) + (test.flow.toastClosing ? ", pill closing" : "")
                     + (w ? ", window pill " + popup(w) + (w.counting ? " counting" : "") + " left " + w.countdownLeft : "")
                     + "; stage running " + test.stage.running + (test.stage.due ? " due" : "") + (test.stage.cards.busy ? " cards" : "")
                     + (test.stage.pills.busy ? " pills" : "") + (test.window?.pills?.busy ? " window pills" : ""))
        return false
    }
    // The grab comes first: the audit's walk of the tree takes long enough for a moment to pass
    // and for the pill's seconds to turn.
    function shoot(name, win, moment) {
        const probe = probeMaker.createObject(win.contentItem)
        const overlay = probe.overlay
        probe.destroy()
        const said = "frame " + name + (moment ? " (a moment)" : "") + ": " + test.describe()
        win.contentItem.grabToImage(r => {
            if (!r.saveToFile(test.dir + name + test.suffix + ".png")) console.error("cannot write " + name)
            console.warn(said)
            audit.run(win, overlay)
            test.saved = test.saved.concat([name])
        })
    }
    // A state: it settles (no popup moves, the stage plays nothing), then it is saved.
    // opts: hold (ms the state holds first), win (the window to grab), playing (the stage may
    // play a step), timeout.
    function frame(name, ready, opts) {
        const o = opts ?? {}
        const limit = o.timeout ?? driver.timeout
        return [
            { what: name, timeout: limit,
              until: () => test.stable(test.settled() && (o.playing || test.idle()) && (!ready || ready()), o.hold)
                  || (driver.waited === limit - 100 && test.why(name)),
              then: () => {
                  test.since = 0
                  test.shoot(name, o.win ? o.win() : test.main, false)
              } },
            { what: name + " saved", until: () => test.saved.includes(name) },
        ]
    }
    // A moment of a motion: `at` ms after `base()`, the motion's start.
    function moment(name, base, at, win) {
        return [
            { what: name + ": its motion starts", layout: false, until: () => base() !== undefined || (driver.waited === driver.timeout - 100 && test.why(name)) },
            { what: name, layout: false, until: () => Date.now() >= base() + at - 4,
              then: () => test.shoot(name, win ? win() : test.main, true) },
            { what: name + " saved", layout: false, until: () => test.saved.includes(name) },
        ]
    }
    function end() {
        if (test.ending) return
        test.ending = true
        console.warn("walk " + test.walk + test.suffix + ": saved " + test.saved.length + ": " + test.saved.join(", "))
        if (test.flow) {
            test.flow.quitting = true
            for (const w of test.flow.windows.slice()) test.flow.releaseWindow(w)
            for (const w of test.flow.windowPool) { w.sentOutbox = -1; w.state = null; w.hide() }
        }
        Qt.quit()
        Qt.callLater(() => Qt.exit(0))
    }
    Connections {
        target: driver
        function onBusyChanged() { if (!driver.busy) test.end() }
    }

    // The thread is open: in a compact window, on the reader page.
    function openSteps() { return [
        { what: "the window", until: () => !!test.main && test.main.visible, then: () => {
            test.main.width = test.windowWidth
            test.main.height = test.windowHeight
        } },
        { what: "the mail", until: () => test.main.width === test.windowWidth
              && !!(test.shell = test.find(test.main.contentItem, i => i.compose !== undefined && i.go !== undefined)),
          then: () => test.flow = test.shell.compose },
        { what: "the first thread", until: () => test.shell.compact ? !!test.shell.listPane.listView.itemAtIndex(0) : !!test.shell.thread,
          then: () => { if (test.shell.compact) test.click(test.shell.listPane.listView.itemAtIndex(0)) } },
        { what: "the thread shows", until: () => !!test.shell.thread && (!test.shell.compact || test.shell.page === 2) && test.flow.message >= 0,
          then: () => test.rest() },
    ] }
    // Reply all to the newest message (Shift R), or the reply that R gives.
    function replySteps(text, modifiers) { return [
        { what: "the reply key", until: () => test.stable(!test.flow.replying && test.settled() && test.idle(), 300),
          then: () => { test.since = 0; test.key(Qt.Key_R, modifiers ?? Qt.ShiftModifier) } },
        { what: "the reply box", until: () => test.flow.replying && test.reply.editor.activeFocus,
          then: () => test.type(text) },
    ] }
    function sheetSteps() { return [
        { what: "C", until: () => test.stable(!test.flow.replying && !test.sheet.visible && test.settled() && test.idle(), 300),
          then: () => { test.since = 0; test.key(Qt.Key_C) } },
        { what: "the sheet", until: () => test.sheet.opened && test.sheet.toInput.activeFocus, then: () => {
            test.type("lina@example.com")
            test.key(Qt.Key_Return)
        } },
        { what: "the recipient", until: () => test.sheet.recipients.length === 1,
          then: () => test.click(test.find(test.sheet.contentItem, i => i.label === "Subject" && i.labelFor !== undefined).labelFor) },
        { what: "the subject", until: () => test.main.activeFocusItem?.text === "" && test.main.activeFocusItem.cursorPosition !== undefined, then: () => {
            test.type("Car for Friday")
            test.click(test.sheet.bodyEditor)
        } },
        { what: "the text", until: () => test.sheet.bodyEditor.activeFocus, then: () => {
            test.type("Booked the car for 10.")
            test.rest()
        } },
    ] }
    // Ctrl Enter, and the send's record as `name`.
    function sendSteps(name) { return [
        { what: "Ctrl Enter for " + name, then: () => {
            console.warn("send " + name + ": " + test.describe())
            test.before = test.newestKey()
            test.key(Qt.Key_Return, Qt.ControlModifier)
        } },
        { what: name + " is on its way", until: () => test.newestKey() !== null && test.newestKey() !== test.before,
          then: () => test.keys[name] = test.newestKey() },
    ] }
    // The pill counts the undo window of `name`, and its seconds are still: each new figure rises
    // into place just after the second turns.
    function counting(name) {
        return () => test.record(name)?.shown === "pending" && test.toast.opened && test.toast.counting
            && test.flow.toastOutbox === test.record(name).outbox && test.midSecond(test.record(name))
    }
    function midSecond(record) {
        const part = test.sends.leftMs(record) % 1000
        return part >= 100 && part <= 650
    }
    function cardSays(name, status) { return () => test.cardOf(name)?.status === status }
    // The list's skeleton row holds the place of a copy on its way (View).
    function skeleton() {
        const head = test.shell.listPane.listView.headerItem
        return !!head && head.objectName === "pendingTopRow" && head.visible
    }

    readonly property var steps: {
        const finish = [{ what: "the end", then: () => test.end() }]
        if (test.walk === "reply") return [].concat(
            test.openSteps(), test.replySteps("Thursday works for me. I can bring the projector."), test.sendSteps("first"),
            test.frame("reply-pending", test.counting("first"), { hold: 300 }),
            test.frame("reply-sending", () => test.cardSays("first", "sending")() && test.cardOf("first").edge === "sending"
                       && test.targetOf("first") === "sending"),
            test.moment("reply-seal", () => test.startOf("first", "sentCard"), 96),
            test.moment("reply-sent", () => test.startOf("first", "sentCard"), 1000),
            test.frame("reply-time", () => test.cardSays("first", "time")() && test.record("first").shown === "delivered", { hold: 700 }),
            [{ what: "Reply all on your card", then: () => test.click(test.control(test.cardOf("first"), qsTr("Reply all"))) }],
            test.frame("reply-box", () => test.flow.replying && test.reply.editor.activeFocus),
            [{ what: "its text", then: () => { test.type("Also: can we start at 10 instead of 9?"); test.rest() } }],
            test.frame("reply-box-typed", () => test.reply.editor.length > 30, { hold: 200 }),
            test.sendSteps("second"),
            // A third reply to the second while the server takes it (3 s here): the third waits
            // out its undo window in the pill, over the second's card, which says Sending.
            [{ what: "the second reply's card lands", timeout: 15000,
               until: () => !!test.cardOf("second") && test.cardSays("second", "sending")() && test.idle(),
               then: () => test.key(Qt.Key_R) },
             { what: "the third reply's box", until: () => test.flow.replying && test.reply.editor.activeFocus,
               then: () => { test.type("Yes."); test.rest() } }],
            test.sendSteps("third"),
            [{ what: "reply-twice", timeout: 15000,
               until: () => test.stable(test.settled() && test.idle() && test.record("third")?.shown === "pending" && test.toast.opened
                                        && test.toast.counting && test.flow.toastOutbox === test.record("third").outbox, 150)
                   || test.record("third")?.phase === "sent",
               then: () => {
                   test.since = 0
                   if (!test.cardSays("second", "sending")()) console.warn("reply-twice: the second reply's card no longer says Sending; " + test.describe())
                   test.shoot("reply-twice", test.main, false)
               } },
             { what: "reply-twice saved", until: () => test.saved.includes("reply-twice") }],
            finish)
        if (test.walk === "undo") return [].concat(
            test.openSteps(), test.replySteps(""),
            // A box that never sent: its caret at the start (compare reply-box).
            test.frame("undo-empty", () => test.flow.replying && test.reply.editor.activeFocus),
            [{ what: "its text", then: () => test.type("Thursday works for me.") }],
            // The box before Send: what Undo must give back.
            test.frame("undo-open", () => test.flow.replying && test.reply.editor.activeFocus),
            test.sendSteps("first"),
            test.frame("undo-before", test.counting("first"), { hold: 300 }),
            [{ what: "Undo", then: () => {
                test.clickAt = Date.now()
                test.click(test.control(test.toast.contentItem, qsTr("Undo")))
            } }],
            test.moment("undo", () => test.clickAt, 230),
            test.frame("undo-back", () => test.flow.replying && test.reply.editor.activeFocus && !test.toast.visible
                       && test.reply.editor.content().text.startsWith("Thursday works for me.")),
            finish)
        if (test.walk === "quit") return [].concat(
            test.openSteps(), test.sheetSteps(), test.sendSteps("new"),
            test.frame("quit-before", test.counting("new"), { hold: 300 }),
            [{ what: "Ctrl Q", then: () => test.key(Qt.Key_Q, Qt.ControlModifier) }],
            test.frame("quit", () => test.flow.quitDialog.opened && test.flow.heldOutbox >= 0, { hold: 600 }),
            [{ what: "Cancel", then: () => test.click(test.control(test.flow.quitDialog.contentItem, qsTr("Cancel"))) }],
            test.frame("quit-cancel", () => !test.flow.quitDialog.visible && test.counting("new")() && test.flow.heldOutbox < 0, { hold: 300 }),
            finish)
        if (test.walk === "pill") return [].concat(
            test.openSteps(), test.sheetSteps(), test.sendSteps("new"),
            test.frame("pill-countdown", test.counting("new"), { hold: 300 }),
            test.frame("pill-sending", () => test.targetOf("new") === "sending" && test.toast.opened && !test.toast.counting
                       && test.toast.message.startsWith("Sending") && test.toast.edge === "sending"),
            test.moment("pill-seal", () => test.startOf("new", "sentPill"), 96),
            test.moment("pill-sent", () => test.startOf("new", "sentPill"), 1000),
            [{ what: "View", then: () => test.click(test.control(test.toast.contentItem, qsTr("View"))) }],
            test.frame("sent-list", () => test.shell.mailbox === "sent" && test.skeleton()),
            finish)
        if (test.walk === "view") return [].concat(
            test.openSteps(), test.sheetSteps(), test.sendSteps("new"),
            [{ what: "the Sent pill", timeout: 15000, layout: false,
               until: () => test.toast.opened && test.toast.message.startsWith("Sent") && !!test.control(test.toast.contentItem, qsTr("View")),
               then: () => test.click(test.control(test.toast.contentItem, qsTr("View"))) }],
            // The copy can come before the list has settled: the skeleton row may show only for a
            // moment.
            [{ what: "sent-list", timeout: 15000,
               until: () => test.stable(test.settled() && test.shell.mailbox === "sent" && test.skeleton(), 60)
                   || test.shell.mailbox === "sent" && !test.shell.listPane.pendingTop && test.shell.listPane.currentIndex >= 0,
               then: () => {
                   test.since = 0
                   if (test.skeleton()) test.shoot("sent-list", test.main, false)
                   else console.warn("sent-list: the copy came before the skeleton row was seen; " + test.describe())
               } }],
            test.frame("sent-list-copy", () => test.shell.mailbox === "sent" && !test.shell.listPane.pendingTop && test.shell.listPane.currentIndex >= 0,
                       { timeout: 15000 }),
            finish)
        if (test.walk === "off") return [].concat(
            test.openSteps(), test.replySteps("Thursday works for me. I can bring the projector."), test.sendSteps("first"),
            test.moment("off-direct-rise", () => test.startOf("first", "directRise"), 230),
            test.moment("off-direct", () => test.endOf("first", "directRise"), 40),
            test.sheetSteps(), test.sendSteps("new"),
            test.frame("off-pill", () => test.toast.opened && test.toast.message === "Sending “Car for Friday”", { hold: 200 }),
            finish)
        if (test.walk === "busy") return [].concat(
            test.openSteps(), test.replySteps("Thursday works for me."), test.sendSteps("first"),
            // The demo server refuses the first try at once. When the tracker never saw the try
            // leave, the pill shows the window as over (overdue) until the next try; when it saw
            // it, the card says Retrying. Each run shows one of them.
            [{ what: "the window ends", timeout: 15000, until: () => !!test.record("first") && test.targetOf("first") !== "pending" || test.record("first")?.phase === "overdue" }],
            [{ what: "overdue or on its way", timeout: 15000,
               until: () => test.stable(test.record("first")?.phase === "overdue" && test.toast.opened && !test.toast.counting && test.idle(), 400)
                   || test.targetOf("first") !== "pending",
               then: () => {
                   test.since = 0
                   if (test.record("first")?.phase === "overdue") test.shoot("reply-overdue", test.main, false)
                   else console.warn("reply-overdue: not in this run (the tracker saw the try leave)")
               } }],
            [{ what: "Retrying, or sent", timeout: 20000,
               until: () => test.stable(test.cardSays("first", "retrying")() && test.settled() && test.idle(), 450)
                   || test.record("first")?.phase === "sent",
               then: () => {
                   test.since = 0
                   if (test.cardSays("first", "retrying")()) test.shoot("reply-retrying", test.main, false)
                   else console.warn("reply-retrying: not in this run; " + test.describe())
               } },
             { what: "saved", until: () => test.saved.length >= 1 || test.record("first")?.phase === "sent" }],
            finish)
        if (test.walk === "offline") return [].concat(
            test.openSteps(), test.replySteps("Thursday works for me."), test.sendSteps("first"),
            test.frame("reply-queued", () => test.cardSays("first", "queued")() && test.cardOf("first").edge === "queued", { hold: 600, timeout: 20000 }),
            test.sheetSteps(), test.sendSteps("new"),
            test.moment("pill-queued", () => test.startOf("new", "queuedPill"), 900),
            finish)
        if (test.walk === "signin" || test.walk === "blocked" || test.walk === "reject") {
            const kind = { signin: "auth", blocked: "blocked", reject: "recipient" }[test.walk]
            const name = { signin: "reply-auth", blocked: "reply-blocked", reject: "reply-failed" }[test.walk]
            const note = label => test.control(test.cardOf("first"), label)
            // The note's fix: Sign in and Open account open the account's settings.
            const fix = test.walk === "reject" ? [] : [].concat(
                [{ what: "the note's fix", then: () => test.click(note(test.walk === "signin" ? qsTr("Sign in") : qsTr("Open account"))) }],
                test.frame(name + "-fix", () => test.main.settingsOpen))
            const more = test.walk !== "reject" ? [] : [].concat(
                // The Outbox keeps the message: its count shows in the sidebar.
                [{ what: "Expand sidebar", then: () => test.click(test.control(test.main.contentItem, qsTr("Expand sidebar"))) }],
                test.frame("reply-failed-sidebar", () => test.shell.panelShown),
                [{ what: "Collapse sidebar", then: () => { test.click(test.control(test.main.contentItem, qsTr("Collapse sidebar"))); test.rest() } },
                 // Try again sends it again, and the server refuses it again.
                 { what: "Try again", then: () => { test.before = test.record("first").attempts; test.click(note(qsTr("Try again"))) } },
                 { what: "the new try", timeout: 10000, until: () => test.record("first")?.phase !== "failed" || test.record("first")?.attempts > test.before }],
                test.frame("reply-failed-again", () => test.cardSays("first", "failed")(), { hold: 600, timeout: 20000 }),
                // Edit gives the reply back to its box, and the card goes.
                [{ what: "Edit", then: () => test.click(note(qsTr("Edit"))) }],
                test.frame("reply-failed-edit", () => test.flow.replying && test.reply.editor.activeFocus && !test.cardOf("first")
                           && test.reply.editor.content().text.startsWith("Thursday works for me.")),
                [{ what: "the box closes", then: () => test.key(Qt.Key_Escape) }],
                test.sheetSteps(), test.sendSteps("new"),
                test.frame("pill-error", () => test.toast.opened && test.toast.error && test.toast.message.includes("Car for Friday"), { hold: 300, timeout: 20000 }),
                [{ what: "Open Outbox", then: () => test.click(test.control(test.toast.contentItem, qsTr("Open Outbox"))) }],
                test.frame("pill-error-outbox", () => test.shell.mailbox === "outbox" && !test.toast.visible))
            return [].concat(
                test.openSteps(), test.replySteps("Thursday works for me. I can bring the projector."), test.sendSteps("first"),
                test.frame(name, () => test.cardSays("first", "failed")() && test.cardOf("first").banner?.kind === kind, { hold: 600, timeout: 20000 }),
                fix, more, finish)
        }
        if (test.walk === "window") return [].concat(
            test.openSteps(), test.sheetSteps(),
            [{ what: "pop out", then: () => test.key(Qt.Key_Return, Qt.ControlModifier | Qt.ShiftModifier) },
             { what: "its window", until: () => test.flow.windows.length === 1 && test.flow.windows[0].active,
               then: () => test.window = test.flow.windows[0] }],
            test.sendSteps("new"),
            test.frame("window-pill", () => test.window.toast.opened && test.window.toast.counting && test.midSecond(test.record("new")),
                       { hold: 300, win: () => test.window }),
            test.frame("window-error", () => test.window.toast.opened && test.window.toast.error && !!test.control(test.window.toast.contentItem, qsTr("Edit")),
                       { hold: 300, win: () => test.window, timeout: 20000 }),
            // Edit gives the form back in the same window.
            [{ what: "Edit", then: () => test.click(test.control(test.window.toast.contentItem, qsTr("Edit"))) }],
            test.frame("window-edit", () => !test.window.toast.visible && test.window.state !== null && test.window.form.subject === "Car for Friday",
                       { win: () => test.window }),
            finish)
        if (test.walk === "compact") return [].concat(
            test.openSteps(), test.replySteps("Thursday works for me."), test.sendSteps("first"),
            test.frame("compact", test.counting("first"), { hold: 300 }),
            [{ what: "the reply has left", timeout: 20000, until: () => test.record("first")?.shown === "delivered" && test.idle() && test.settled(),
               then: () => test.click(test.control(test.main.contentItem, qsTr("Back to list"))) },
             { what: "the list", until: () => test.shell.page === 1, then: () => test.rest() }],
            test.sheetSteps(), test.sendSteps("new"),
            test.moment("compact-sent", () => test.startOf("new", "sentPill"), 1000),
            finish)
        if (test.walk === "reduced") return [].concat(
            test.openSteps(), test.replySteps("Thursday works for me. I can bring the projector."), test.sendSteps("first"),
            test.frame("reduced-pill", test.counting("first"), { hold: 300 }),
            test.frame("reduced", () => test.cardSays("first", "sending")() && test.targetOf("first") === "sending", { hold: 300 }),
            finish)
        if (test.walk === "capped") return [].concat(
            test.openSteps(), test.replySteps("Thursday works for me."), test.sendSteps("first"),
            [{ what: "queued, with its light", timeout: 20000,
               until: () => test.stable(test.cardSays("first", "queued")() && test.idle() && test.edgeIn(test.cardOf("first"))?.capped === false, 600),
               then: () => {
                   test.since = 0
                   other.visible = true
                   other.requestActivate()
               } },
             { what: "another window is active", until: () => !test.main.active }],
            test.frame("capped", () => !test.main.active && test.edgeIn(test.cardOf("first"))?.capped === true, { hold: 400, timeout: 30000 }),
            [{ what: "the window comes back", then: () => { other.visible = false; test.main.requestActivate() } }],
            finish)
        return [{ what: "a walk", then: () => { throw new Error("no walk " + test.walk) } }]
    }

    StepDriver {
        id: driver
        windows: test.main ? [test.main].concat(test.flow?.windowPool ?? []) : []
        // Moments are timed from these ticks.
        interval: 5
        // A countdown is 5.9 s, and a send of a stage waits for its server.
        timeout: 20000
        steps: test.steps
    }
}
