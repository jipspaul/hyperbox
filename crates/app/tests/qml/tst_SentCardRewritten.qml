import QtQuick
import Hyperbox
import Hyperbox.Ui
import "../../qml" as App
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. What a reply's card covers, from the tracker's inputs alone. A
// draft that carries the send's Message-ID (a large send through Graph goes through one) is covered
// and is never the copy. A copy whose Message-ID a server rewrote is your new message dated within
// 5 minutes of the Date that left: an older message of yours, or one of the thread when the send
// began, is not; with two such sends, the oldest message goes to the oldest send. Off screen, a
// card whose copy is here goes; a card whose copy never came stays while its thread shows, also
// past its time, and goes once the thread is off screen. A copy the sync named for one send is
// never the fallback copy of another.
Item {
    id: test
    readonly property bool busy: driver.busy

    readonly property int thread: 7
    readonly property int sentAt: 1800000100
    readonly property var lina: [{ name: "Lina Haddad", email: "lina@example.com", field: "to", invalid: false }]
    property var found: []
    property real mark: 0

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    function message(id, fields) {
        return Object.assign({ id, from: "Lina Haddad", sender: { name: "Lina Haddad", email: "lina@example.com" }, to: [], cc: [], bcc: [],
            reply_to: [], can_reply_all: false, can_reply_list: false, message_id: "m" + id + "@example.com", account_name: "Gmail",
            folders: [], images_from: "", to_line: "to you", date: test.sentAt - 3600, size: 100, snippet: "", body: [], html: false,
            plain: false, remote_content: false, attachments: [], unread: false, starred: false, loading: false, draft: false,
            draft_key: null }, fields)
    }
    function mine(id, date, fields) { return message(id, Object.assign({ from: "You", sender: { name: "", email: "me@example.com" }, date }, fields)) }
    function row(outbox, messageId, state) {
        return { id: outbox, account: 1, messageId, reply: 3, subject: "Re: Car", to: ["Lina Haddad"], sendAt: 0, sendAtMs: -1,
                 undoWindow: false, heldMs: null, sentDate: null, state, reason: "", failure: null, scheduled: false, cancelOnReply: false }
    }
    function sent(outbox, messageId, date) { return { id: outbox, account: 1, messageId, how: "sent", atMs: 0, date, copy: null } }
    function preview(outbox) {
        return JSON.stringify({ outbox, pendingId: -(outbox + 1), messageId: "x", thread: test.thread,
                                view: mine(-(outbox + 1), test.sentAt, { message_id: "x" }) })
    }
    function send(key, outbox) {
        tracker.begin({ key, kind: "reply", account: 1, thread: test.thread, message: 3, draftId: "d" + key, recipients: test.lina,
                        subject: "Re: Car", text: "Booked." }, {}, "reply", test, 0)
        tracker.acked(key, outbox, -1)
        reader.outboxPreviewed(outbox, test.preview(outbox))
    }
    function record(key) { return tracker.recordFor(key) }
    function covered(id) { return tracker.coveredIds.split(",").map(Number).includes(id) }
    function shown(id) { return tracker.shownMessages.some(m => m.id === id) }

    // The thread when the sends begin: Lina's message, and a message of yours close in time to
    // the Date that leaves.
    readonly property var base: [message(3, {}), mine(4, test.sentAt - 60)]

    // The reader's part: the previews the tracker asks for, and their answers.
    Item {
        id: reader
        signal outboxPreviewed(real outbox, string json)
        property var asked: []
        property var forgotten: []
        function previewOutbox(outbox) { asked = asked.concat([outbox]) }
        function forgetPreview(outbox) { forgotten = forgotten.concat([outbox]) }
    }
    App.SendTracker {
        id: tracker
        reader: reader
        accounts: [{ id: 1 }]
        accountStates: [{ id: 1, state: "idle" }]
        onCopyFound: (pendingId, copyId) => test.found = test.found.concat([[pendingId, copyId]])
    }

    StepDriver {
        id: driver
        steps: [
            { what: "two replies leave", then: () => {
                  tracker.thread = test.thread
                  tracker.messages = test.base
                  test.send(1, 10)
                  test.send(2, 11)
                  tracker.rows = [test.row(10, "a@hyperbox.email", "sending"), test.row(11, "b@hyperbox.email", "sending")]
              } },
            { what: "they have cards", until: () => tracker.outgoingFor(test.thread).length === 2,
              then: () => {
                  tracker.rows = []
                  tracker.done = [test.sent(10, "a@hyperbox.email", test.sentAt), test.sent(11, "b@hyperbox.email", test.sentAt + 20)]
              } },
            { what: "they left", until: () => record(1)?.phase === "sent" && record(2)?.phase === "sent",
              then: () => {
                  check(tracker.statusOf(record(1)) === "sending" && tracker.edgeOf(record(1)) === "sending",
                        "a card that left keeps its look until its Sent moment, got " + tracker.statusOf(record(1)) + ", " + tracker.edgeOf(record(1)))
                  tracker.markShown(1, "delivering")
                  check(tracker.statusOf(record(1)) === "sent" && tracker.edgeOf(record(1)) === "sent",
                        "Sent and the seal from its Sent moment, got " + tracker.statusOf(record(1)) + ", " + tracker.edgeOf(record(1)))
                  tracker.markShown(1, "delivered")
                  tracker.markShown(2, "delivered")
                  // Graph's hidden send draft with the first send's Message-ID, a message of yours
                  // from long before, and two new messages of yours near the Date that left.
                  tracker.messages = test.base.concat([
                      mine(20, test.sentAt, { message_id: "a@hyperbox.email", draft: true }),
                      mine(21, test.sentAt - 4000),
                      mine(22, test.sentAt + 5, { message_id: "rewritten-1@server.example.com" }),
                      mine(23, test.sentAt + 30, { message_id: "rewritten-2@server.example.com" })
                  ])
              } },
            { what: "the copies are found", until: () => tracker.copyOf(record(1)) >= 0 && tracker.copyOf(record(2)) >= 0,
              then: () => {
                  check(tracker.copyOf(record(1)) === 22 && tracker.copyOf(record(2)) === 23,
                        "the oldest new message goes to the oldest send, got " + tracker.copyOf(record(1)) + " and " + tracker.copyOf(record(2)))
                  check(covered(20) && !shown(20), "the draft with the send's Message-ID is covered")
                  check(covered(22) && covered(23) && !shown(22) && !shown(23), "the copies are covered, got " + tracker.coveredIds)
                  check(!covered(4) && shown(4) && !covered(21) && shown(21), "your other messages show, got " + tracker.coveredIds)
                  check(test.found.length === 2 && test.found[0][0] === -11 && test.found[0][1] === 22, "each copy is told once, got " + JSON.stringify(test.found))
                  check(tracker.resolve(-11) === 22 && tracker.resolve(-12) === 23 && tracker.resolve(3) === 3, "a pending id resolves to its copy")
                  check(tracker.replyTarget(test.thread) === 23, "the newest card answers as its copy")
                  check(!tracker.holdsReplyBar(test.thread), "the reply bar does not wait for sends that left")
                  check(tracker.statusOf(record(1)) === "time" && tracker.edgeOf(record(1)) === "sent",
                        "a card whose Sent moment showed shows its time, its light sealed")
                  tracker.thread = 8
              } },
            { what: "off screen, the cards whose copy is here go", until: () => tracker.records.length === 0,
              then: () => {
                  check(tracker.outgoingFor(test.thread).length === 0, "no card left")
                  check(reader.asked.join() === "10,11" && reader.forgotten.join() === "10,11", "each preview is asked once and goes with its send, got "
                        + reader.asked.join() + " and " + reader.forgotten.join())
                  tracker.thread = test.thread
                  tracker.messages = test.base
                  tracker.retireAfter = 50
                  test.send(3, 12)
                  tracker.rows = [test.row(12, "c@hyperbox.email", "sending")]
              } },
            { what: "a third reply has its card", until: () => tracker.outgoingFor(test.thread).length === 1,
              then: () => {
                  tracker.rows = []
                  tracker.done = [test.sent(12, "c@hyperbox.email", test.sentAt + 100)]
              } },
            { what: "it left, and its copy never comes", until: () => record(3)?.phase === "sent",
              then: () => {
                  tracker.markShown(3, "delivered")
                  test.mark = Date.now()
              } },
            { what: "past its time, it stays while its thread shows", until: () => Date.now() - test.mark > 200,
              then: () => {
                  tracker.sync()
                  check(tracker.records.length === 1 && tracker.outgoingFor(test.thread).length === 1, "the card stays on screen")
                  tracker.thread = 8
              } },
            { what: "off screen, it goes", until: () => tracker.records.length === 0,
              then: () => {
                  tracker.thread = test.thread
                  tracker.messages = test.base
                  test.send(4, 13)
                  test.send(5, 14)
                  tracker.rows = [test.row(13, "d@hyperbox.email", "sending"), test.row(14, "e@hyperbox.email", "sending")]
              } },
            { what: "two more replies have cards", until: () => tracker.outgoingFor(test.thread).length === 2,
              then: () => {
                  tracker.rows = []
                  // The sync names the first send's copy; the second send's copy is not known yet.
                  const named = test.sent(13, "d@hyperbox.email", test.sentAt + 200)
                  named.copy = { message: 30, thread: test.thread, loading: false }
                  tracker.done = [named, test.sent(14, "e@hyperbox.email", test.sentAt + 210)]
              } },
            { what: "they left", until: () => record(4)?.phase === "sent" && record(5)?.phase === "sent",
              then: () => {
                  tracker.messages = test.base.concat([
                      mine(30, test.sentAt + 200, { message_id: "rewritten-3@server.example.com" }),
                      mine(31, test.sentAt + 210, { message_id: "rewritten-4@server.example.com" })
                  ])
              } },
            { what: "a copy the sync named is no other send's", until: () => tracker.copyOf(record(5)) >= 0,
              then: () => check(tracker.copyOf(record(4)) === 30 && tracker.copyOf(record(5)) === 31,
                                "each send keeps its own copy, got " + tracker.copyOf(record(4)) + " and " + tracker.copyOf(record(5))) }
        ]
    }
}
