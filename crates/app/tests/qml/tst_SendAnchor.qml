import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. The reader follows its newest message while a thread opens
// (ReaderPane.anchor). Your reply's card joins the thread at its launch, after that message: the
// anchor stays the newest message of the thread in every frame, never the card, and the card's
// insert moves nothing on screen: the newest message keeps its place. With the send's motions
// (SendStage), the reader moves only through their glide: the newest message ends where the motion
// put it, and its place changed in no frame before the motion started.
Item {
    id: test
    readonly property bool busy: driver.busy
    readonly property int timeout: 60000

    readonly property var compose: shell.compose
    readonly property var sends: compose.sends
    readonly property var stack: shell.messageStack
    readonly property var pane: shell.readerPane
    readonly property var reply: compose.replyEditor
    readonly property string subject: "Flight change for Friday"
    readonly property Item stage: compose.stage ?? null

    property bool sampling: false
    property int frames: 0
    property int strays: 0
    property string stray
    property Item newest: null
    property real placeAtInsert: NaN
    property real placeAfterInsert: NaN
    property bool inserted: false
    // With the send's motions: the newest message's place in the last frame, and the frames in
    // which it moved while no motion ran.
    property real lastPlace: NaN
    property int jumps: 0

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    function placeOf(item) { return item.mapToItem(null, 0, 0).y }

    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Connections {
        target: test.stack
        // The card is made: the newest message's place before the layout takes the card in.
        function onOutgoingCardAdded(outbox, card) {
            if (!test.sampling || test.inserted) return
            test.inserted = true
            test.newest = test.stack.newestCard
            test.placeAtInsert = test.placeOf(test.newest)
        }
    }
    Connections {
        target: test.Window.window
        function onFrameSwapped() {
            if (!test.sampling) return
            test.frames++
            const anchor = test.pane.anchor
            if (anchor !== test.stack.newestCard || anchor?.outgoingCard === true || anchor === null) {
                test.strays++
                test.stray = String(anchor)
            }
            if (test.inserted && isNaN(test.placeAfterInsert)) test.placeAfterInsert = test.placeOf(test.newest)
            // Until the Sent message settles: the reply bar then comes in with its own glide.
            if (test.stage && test.stack.newestCard && test.sends.records[0]?.shown !== "delivered") {
                const place = test.placeOf(test.stack.newestCard)
                if (test.stage.idle && !isNaN(test.lastPlace) && place !== test.lastPlace) test.jumps++
                test.lastPlace = place
            }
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
            { what: "the demo thread opens, its reader following its newest message",
              until: () => shell.thread?.subject === test.subject && shell.messages.length === 3 && stack.newestCard?.pageReady && pane.anchor === stack.newestCard,
              then: () => {
                  composeFile.setValue("undoSend", 5)
                  key(Qt.Key_R)
              } },
            { what: "R opens the box", until: () => compose.replying && reply.editor.activeFocus,
              then: () => {
                  type("Booked the car for 9.")
                  test.sampling = true
                  key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "it launches: its card joins the thread", until: () => test.inserted && !isNaN(test.placeAfterInsert) && stack.outgoingCards.length === 1,
              layout: false,
              then: () => {
                  check(stack.newestCard === test.newest && !test.newest.outgoingCard, "the newest message stays the newest card")
                  if (!test.stage)
                      check(test.placeAfterInsert === test.placeAtInsert,
                            "the card's insert moved the newest message from " + test.placeAtInsert + " to " + test.placeAfterInsert)
              } },
            { what: "it leaves, and every motion ends", until: () => sends.records[0]?.shown === "delivered" && (!test.stage || test.stage.idle),
              then: () => {
                  test.sampling = false
                  check(test.frames > 0, "frames were drawn")
                  check(test.strays === 0, "the reader's anchor was not the newest message in " + test.strays + " of " + test.frames + " frames: " + test.stray)
                  check(pane.anchor === stack.newestCard && stack.newestCard === test.newest, "the anchor is the newest message of the thread")
                  check(test.jumps === 0, "the reader moved in " + test.jumps + " frames with no motion running")
              } }
        ]
    }
}
