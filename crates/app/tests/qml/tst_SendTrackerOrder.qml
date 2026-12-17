import QtQuick
import Hyperbox
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. SendTracker on made-up engine facts, with no engine: the ack,
// the row and the outcome in all six orders end in the same sent record, and none is left once
// its Sent moment showed; a lagged event stream (the row gone and an outcome, no delivered) and a
// pruned outcome end as sent;
// unknown ids change nothing; an Undo that fails comes back with or without an undo on its way;
// an Account that goes takes its sends; offline, a send seen leaving is a probe for 400 ms and no
// try; past the window a send is overdue, or waits for a sign-in or a blocked submission, with no
// event; with Undo send off nothing counts down, also before the ack's row is listed; Retrying only
// after a try; the Via names of Undo;
// holds go to the engine only while a send counts down, the quit's too; the quit and the sidebar
// count a send whose row came before its ack once; a sync phase of an Account changes no output;
// the countdown's tick changes no record, and two countdowns tick on their own seconds; the row
// status and the outgoing card change with each change of their record.
Item {
    id: test
    readonly property bool busy: driver.busy
    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    function same(a, b) { return JSON.stringify(a) === JSON.stringify(b) }

    readonly property var idle: ({ id: 1, state: "idle", blocked: {} })
    Component { id: maker; SendTracker {} }
    // A tracker of Account 1, and what it asks the flow and releases.
    function tracker(inputs) {
        const t = maker.createObject(test, Object.assign({ accounts: [{ id: 1 }], accountStates: [test.idle] }, inputs ?? {}))
        const log = { undo: [], hold: [], released: [] }
        t.undoWanted.connect(outbox => log.undo.push(outbox))
        t.holdWanted.connect((outbox, held) => log.hold.push([outbox, held]))
        t.released.connect(r => log.released.push(r))
        return { t, log }
    }
    function reply(key) { return { key, kind: "reply", account: 1, thread: 7, message: 70, draftId: "d" + key, subject: "Re: Car" } }
    function message(key) { return { key, kind: "new", account: 1, thread: -1, message: -1, draftId: "d" + key, subject: "Car" } }
    function row(id, state, fields) {
        return Object.assign({ id, account: 1, messageId: "m" + id + "@example.com", reply: 70, subject: "Re: Car", to: ["Lina"],
                               sendAt: 0, sendAtMs: Date.now() + 10000, undoWindow: state === "queued", heldMs: null,
                               sentDate: null, state, reason: "", failure: null, scheduled: false, cancelOnReply: false }, fields ?? {})
    }
    function outcome(id, how, date) {
        return { id, account: 1, messageId: "m" + id + "@example.com", how, atMs: Date.now(), date: how === "sent" ? date : null, copy: null }
    }
    function phase(x, key) { return x.t.recordFor(key)?.phase ?? "gone" }

    property var probe
    property var late: []
    property var ticking
    property var twoTicks
    property int tickRev: -1
    property var tickRows
    property real mark: 0

    StepDriver {
        id: driver
        steps: [
            { what: "the six orders of the ack, the row and the outcome", then: () => {
                const orders = [["ack", "row", "out"], ["ack", "out", "row"], ["row", "ack", "out"],
                                ["row", "out", "ack"], ["out", "ack", "row"], ["out", "row", "ack"]]
                for (const order of orders) {
                    const x = test.tracker()
                    x.t.begin(test.reply(1), {}, "reply", null, 10940)
                    for (const fact of order) {
                        if (fact === "ack") x.t.acked(1, 5, Date.now() + 10000)
                        else if (fact === "row") x.t.rows = [test.row(5, "sending")]
                        else x.t.done = [test.outcome(5, "sent", 1765900000)]
                        x.t.sync()
                    }
                    // The row is gone once its outcome is in, and the window showed it sent.
                    x.t.rows = []
                    x.t.markShown(1, "delivered")
                    x.t.sync()
                    const last = x.log.released[0]
                    test.check(x.t.records.length === 0 && x.log.released.length === 1, order + ": one record, released once")
                    test.check(last?.key === 1 && last.outbox === 5 && last.phase === "sent" && last.sentDate === 1765900000,
                               order + ": the same final record, got " + JSON.stringify(last))
                    test.check(x.log.undo.length === 0 && x.log.hold.length === 0, order + ": nothing asked of the engine")
                    test.check(x.t.unackedWaiting === 0 && x.t.quietCount === 0, order + ": nothing waits")
                }
            } },
            { what: "a lagged stream, a pruned outcome and unknown ids", then: () => {
                const lagged = test.tracker()
                lagged.t.begin(test.reply(2), {}, "reply", null, 0)
                lagged.t.acked(2, 6, -1)
                lagged.t.rows = [test.row(6, "sending")]
                lagged.t.sync()
                test.check(test.phase(lagged, 2) === "sending", "sending, got " + test.phase(lagged, 2))
                // The reload after missed events: the row is gone and its outcome is in; no delivered came.
                lagged.t.rows = []
                lagged.t.done = [test.outcome(6, "sent", 1765900001)]
                lagged.t.markShown(2, "delivered")
                lagged.t.sync()
                test.check(lagged.log.released[0]?.phase === "sent" && lagged.t.target(lagged.log.released[0]) === "delivered",
                           "the reload reaches delivered")
                const pruned = test.tracker()
                pruned.t.begin(test.message(3), {}, "sheet", null, 0)
                pruned.t.acked(3, 7, -1)
                pruned.t.rows = [test.row(7, "sending")]
                pruned.t.sync()
                pruned.t.rows = []
                pruned.t.markShown(3, "delivered")
                pruned.t.sync()
                test.check(pruned.log.released[0]?.phase === "sent", "a row seen and gone with no outcome left")
                const unknown = test.tracker()
                const rev = unknown.t.revision
                test.check(unknown.t.acked(99, 8, 0) === null, "an ack of a key this run did not send")
                test.check(test.same(unknown.t.undone(8, "{}"), { record: null, via: "" }), "an undone of an unknown id")
                test.check(unknown.t.undoFailed(8) === null && !unknown.t.delivered(8) && unknown.t.refused(99, "No.") === null,
                           "undoFailed, delivered and refused of unknown ids")
                unknown.t.done = [test.outcome(8, "sent", 1)]
                unknown.t.rows = [test.row(9, "queued")]
                unknown.t.sync()
                test.check(unknown.t.revision === rev && unknown.log.released.length === 0 && unknown.log.undo.length === 0,
                           "facts of unknown ids change nothing")
            } },
            { what: "Undo, its failure, and an Undo before the ack", then: () => {
                const x = test.tracker()
                x.t.begin(test.message(4), {}, "sheet", null, 10940)
                x.t.acked(4, 10, Date.now() + 10000)
                x.t.rows = [test.row(10, "queued")]
                x.t.sync()
                test.check(test.phase(x, 4) === "pending", "pending, got " + test.phase(x, 4))
                test.check(x.t.undo(10, "toast") && test.same(x.log.undo, [10]) && x.t.recordFor(4).undoing === "toast", "Undo asks the engine")
                test.check(!x.t.undo(10, "z") && x.log.undo.length === 1, "a second Undo asks nothing")
                const was = x.t.undoFailed(10)
                test.check(was.undoing === "toast" && x.t.recordFor(4).undoing === "", "a failed Undo ends the undo on its way")
                x.t.sync()
                test.check(test.phase(x, 4) === "pending", "it counts down again")
                const rev = x.t.revision
                test.check(x.t.undoFailed(10).undoing === "" && x.t.revision === rev, "a retry's failure only tells")
                x.t.begin(test.message(5), {}, "sheet", null, 10940)
                test.check(x.t.undoSubmitting(5, "z") && x.log.undo.length === 1, "an Undo before the ack waits for it")
                x.t.acked(5, 11, Date.now() + 10000)
                test.check(test.same(x.log.undo, [10, 11]), "the ack sends the Undo, got " + JSON.stringify(x.log.undo))
                x.t.undone(11, "{}")
                x.t.sync()
                test.check(x.t.recordFor(5)?.phase === "undone" && x.log.released.length === 0, "taken back: it waits for its composer")
                x.t.release(5)
                test.check(x.t.recordFor(5) === null, "released once its composer has it")
            } },
            { what: "an Account that goes, Undo send off, Retrying, Via names", then: () => {
                const gone = test.tracker()
                gone.t.begin(test.message(6), {}, "sheet", null, 10940)
                gone.t.acked(6, 12, Date.now() + 10000)
                gone.t.rows = [test.row(12, "queued")]
                gone.t.sync()
                gone.t.accounts = []
                gone.t.sync()
                const last = gone.log.released[0]
                test.check(gone.t.records.length === 0 && last?.phase === "undone" && gone.t.target(last) === "removed",
                           "the send of an Account that went is removed, got " + JSON.stringify(last))
                const off = test.tracker()
                off.t.begin(test.message(7), {}, "sheet", null, 0)
                off.t.acked(7, 13, Date.now() + 5000)
                // The engine opens a window of 0 ms: the deadline is not one.
                off.t.rows = [test.row(13, "queued", { sendAtMs: Date.now() + 5000, undoWindow: true })]
                off.t.sync()
                test.check(test.phase(off, 7) === "waiting" && off.t.target(off.t.recordFor(7)) === "sending",
                           "with Undo send off nothing counts down, got " + test.phase(off, 7))
                test.check(off.t.undoable === null, "nothing for Z to take back")
                // Its ack can come before its row is listed: it is on its way from the ack.
                const early = test.tracker()
                early.t.begin(test.message(9), {}, "sheet", null, 0)
                early.t.acked(9, 15, Date.now())
                early.t.sync()
                const acked = early.t.recordFor(9)
                test.check(early.t.target(acked) === "sending" && acked.launchedAt > 0 && early.t.undoable === null,
                           "with Undo send off a send leaves from its ack, before its row is listed, got " + early.t.target(acked))
                const busy = test.tracker({ accountStates: [{ id: 1, state: "busy", blocked: {} }] })
                busy.t.begin(test.message(8), {}, "sheet", null, 0)
                busy.t.acked(8, 14, -1)
                busy.t.rows = [test.row(14, "queued", { undoWindow: false })]
                busy.t.sync()
                test.check(test.phase(busy, 8) === "waiting", "no Retrying before a try, got " + test.phase(busy, 8))
                busy.t.rows = [test.row(14, "sending")]
                busy.t.sync()
                busy.t.rows = [test.row(14, "queued", { undoWindow: false })]
                busy.t.sync()
                test.check(test.phase(busy, 8) === "retrying" && busy.t.recordFor(8).attempts === 1,
                           "Retrying after a try, got " + test.phase(busy, 8))
                const via = ["toast", "z", "card", "outbox", "delete"].map(how => off.t.viaFor(how))
                test.check(test.same(via, ["toast", "shortcut", "message_card", "button", ""]), "the Via names, got " + JSON.stringify(via))
            } },
            { what: "holds, the quit's holds and the counts before the ack", then: () => {
                const x = test.tracker()
                x.t.begin(test.message(9), {}, "sheet", null, 10940)
                x.t.acked(9, 15, Date.now() + 10000)
                x.t.rows = [test.row(15, "queued")]
                x.t.sync()
                x.t.hoverOutbox = 15
                x.t.sync()
                test.check(test.same(x.log.hold, [[15, true]]) && x.t.heldOutbox === 15, "the pill's hover holds its send")
                x.t.hoverOutbox = -1
                x.t.sync()
                test.check(test.same(x.log.hold[1], [15, false]) && x.t.heldOutbox === -1, "and lets it go")
                x.t.holdForQuit()
                test.check(test.same(x.log.hold[2], [15, true]), "the quit question holds every countdown")
                x.t.begin(test.message(10), {}, "sheet", null, 10940)
                x.t.acked(10, 16, Date.now() + 10000)
                x.t.rows = [test.row(15, "queued"), test.row(16, "queued")]
                x.t.sync()
                test.check(test.same(x.log.hold[3], [16, true]), "also one that starts while it shows")
                const resumed = x.t.releaseQuitHolds()
                test.check(test.same(x.log.hold.slice(4), [[15, false], [16, false]]) && test.same(resumed.map(r => r.outbox), [15, 16]),
                           "the answer lets them go, got " + JSON.stringify(x.log.hold))
                test.check(x.t.releaseQuitHolds().length === 0 && x.log.hold.length === 6, "a second release asks nothing")
                x.t.rows = [test.row(15, "sending"), test.row(16, "queued")]
                x.t.sync()
                x.t.hoverOutbox = 15
                x.t.sync()
                test.check(x.log.hold.length === 6, "no hold for a send past its window")
                const counts = test.tracker({ rows: [test.row(20, "failed", { reason: "550 No such user" })] })
                counts.t.begin(test.message(11), {}, "sheet", null, 10940)
                test.check(counts.t.unackedWaiting === 1 && counts.t.quietCount === 0, "before its row: the quit counts it, the earlier failure shows")
                counts.t.rows = [test.row(20, "failed", { reason: "550 No such user" }), test.row(21, "queued")]
                test.check(counts.t.unackedWaiting === 0 && counts.t.quietCount === 1, "its row came before the ack: counted once, quiet")
                counts.t.acked(11, 21, Date.now() + 10000)
                counts.t.sync()
                test.check(counts.t.unackedWaiting === 0 && counts.t.quietCount === 1, "linked: still once, still quiet")
            } },
            { what: "a sync phase changes no output", then: () => {
                const x = test.tracker({ messages: [{ id: 41, draft: true, draft_key: "d12" }, { id: 42, draft: false, draft_key: null },
                                                    { id: 43, draft: true, draft_key: "another" }] })
                x.t.begin(test.reply(12), {}, "reply", null, 10940)
                x.t.sync()
                test.check(x.t.coveredIds === "41", "the reply covers its mirror draft, got " + x.t.coveredIds)
                const seen = { covered: 0, rows: 0, out: 0 }
                x.t.coveredIdsChanged.connect(() => seen.covered++)
                x.t.rowStatusChanged.connect(() => seen.rows++)
                x.t.outgoingChanged.connect(() => seen.out++)
                const rev = x.t.revision
                for (const phase of ["folders", "headers", "changes"]) {
                    x.t.accountStates = [{ id: 1, state: "syncing", phase, blocked: {} }]
                    x.t.sync()
                }
                test.check(test.same(seen, { covered: 0, rows: 0, out: 0 }) && x.t.revision === rev,
                           "nothing changed, got " + JSON.stringify(seen) + ", revision " + (x.t.revision - rev))
            } },
            { what: "the row status and the outgoing card follow each record change", then: () => {
                const x = test.tracker()
                const seen = { rows: 0, out: 0 }
                x.t.rowStatusChanged.connect(() => seen.rows++)
                x.t.outgoingChanged.connect(() => seen.out++)
                x.t.begin(test.reply(13), {}, "reply", null, 10940)
                x.t.acked(13, 22, Date.now() + 10000)
                // The reader's preview of what leaves: the card is made from it.
                x.t.previewed(22, JSON.stringify({ outbox: 22, pendingId: -23, messageId: "m22@example.com", thread: 7, view: { id: -23 } }))
                x.t.rows = [test.row(22, "queued")]
                x.t.sync()
                test.check(x.t.rowStatus[7]?.status === "countdown" && x.t.rowStatus[7].seconds === 10 && seen.rows === 1,
                           "the countdown, got " + JSON.stringify(x.t.rowStatus))
                test.check(x.t.outgoingFor(7).length === 0 && seen.out === 0, "no card before the launch")
                x.t.rows = [test.row(22, "sending")]
                x.t.sync()
                test.check(x.t.rowStatus[7]?.status === "sending" && seen.rows === 2, "sending")
                const launched = x.t.recordFor(13).launchedAt
                test.check(launched > 0 && test.same(x.t.outgoingFor(7), [{ kind: "outgoing", key: "o22", messageId: -23, at: launched }])
                           && seen.out === 1, "the card from the launch, got " + JSON.stringify(x.t.outgoing))
                x.t.rows = [test.row(22, "failed", { reason: "550 No such user" })]
                x.t.sync()
                test.check(x.t.rowStatus[7]?.status === "notSent" && seen.rows === 3 && seen.out === 1, "not sent")
                x.t.rows = []
                x.t.done = [test.outcome(22, "undone")]
                x.t.sync()
                test.check(test.same(x.t.rowStatus, {}) && test.same(x.t.outgoing, {}) && seen.rows === 4 && seen.out === 2,
                           "it went: no status, no card")
            } },
            { what: "offline, a send seen leaving is a probe", then: () => {
                test.probe = test.tracker({ accountStates: [{ id: 1, state: "offline", blocked: {} }] })
                const x = test.probe
                x.t.begin(test.message(14), {}, "sheet", null, 0)
                x.t.acked(14, 23, -1)
                x.t.rows = [test.row(23, "sending")]
                x.t.sync()
                test.check(test.phase(x, 14) === "queued", "queued while it may be a probe, got " + test.phase(x, 14))
                x.t.rows = [test.row(23, "queued", { undoWindow: false })]
                x.t.sync()
                test.check(test.phase(x, 14) === "queued" && x.t.recordFor(14).attempts === 0, "a probe is no try")
                x.t.rows = [test.row(23, "sending")]
                x.t.sync()
                test.mark = Date.now()
            } },
            { what: "after 400 ms it is sending", until: () => test.phase(test.probe, 14) === "sending", then: () => {
                test.check(Date.now() - test.mark >= 390, "not before 400 ms: " + (Date.now() - test.mark))
                test.probe.t.rows = [test.row(23, "queued", { undoWindow: false })]
                test.probe.t.sync()
                test.check(test.probe.t.recordFor(14).attempts === 1, "a try that lasted is a try")
                // Countdowns that end with no event, and one that ticks.
                for (const [name, state, blocked] of [["overdue", "idle", {}], ["auth", "signIn", {}],
                                                      ["blocked", "idle", { submit: { reason: "adminConsent", help: null } }]]) {
                    const x = test.tracker({ accountStates: [{ id: 1, state, blocked }] })
                    x.t.begin(test.message(15), {}, "sheet", null, 10940)
                    const deadline = Date.now() + 300
                    x.t.acked(15, 24, deadline)
                    x.t.rows = [test.row(24, "queued", { sendAtMs: deadline })]
                    x.t.sync()
                    test.check(test.phase(x, 15) === "pending", name + ": pending in its window")
                    test.late = test.late.concat([{ name, x }])
                }
                test.ticking = test.tracker()
                test.ticking.t.begin(test.reply(16), {}, "reply", null, 10940)
                test.ticking.t.acked(16, 25, Date.now() + 5000)
                test.ticking.t.rows = [test.row(25, "queued", { sendAtMs: Date.now() + 5000 })]
                test.ticking.t.sync()
                test.tickRev = test.ticking.t.revision
                test.tickRows = test.ticking.t.rowStatus
                test.mark = Date.now()
                // Two countdowns half a second apart: each one's seconds follow its own clock.
                test.twoTicks = test.tracker()
                const two = test.twoTicks.t
                two.begin(test.reply(17), {}, "reply", null, 10940)
                two.begin(Object.assign(test.reply(18), { thread: 8 }), {}, "reply", null, 10940)
                two.acked(17, 26, test.mark + 5000)
                two.acked(18, 27, test.mark + 5500)
                two.rows = [test.row(26, "queued", { sendAtMs: test.mark + 5000 }), test.row(27, "queued", { sendAtMs: test.mark + 5500 })]
                two.sync()
            } },
            { what: "past the window, with no event", until: () => test.late.every(l => test.phase(l.x, 15) !== "pending"), then: () => {
                for (const l of test.late)
                    test.check(test.phase(l.x, 15) === l.name, l.name + " at the deadline, got " + test.phase(l.x, 15))
            } },
            { what: "past the first countdown's second", until: () => Date.now() - test.mark > 1300, then: () => {
                const status = test.twoTicks.t.rowStatus
                test.check(status[7]?.seconds === 4 && status[8]?.seconds === 5,
                           "each countdown ticks on its own second: " + JSON.stringify(status))
            } },
            { what: "three seconds of ticks", until: () => Date.now() - test.mark > 3050, then: () => {
                const x = test.ticking
                test.check(x.t.revision === test.tickRev, "the tick changed a record: revision " + (x.t.revision - test.tickRev))
                test.check(test.tickRows[7].seconds === 5 && x.t.rowStatus[7].seconds === 2,
                           "the seconds follow the clock: " + JSON.stringify(test.tickRows) + " then " + JSON.stringify(x.t.rowStatus))
                test.check(x.t.secondsLeft(x.t.recordFor(16)) === 2, "secondsLeft " + x.t.secondsLeft(x.t.recordFor(16)))
            } },
        ]
    }
}
