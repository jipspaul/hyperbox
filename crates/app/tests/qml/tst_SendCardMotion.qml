// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtQuick
import QtQuick.Layouts
import Hyperbox.Ui
import "../../qml" as App
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. SendCardMotion, the part of the send stage that moves your own
// reply in the reader, on stand-in outgoing cards (the send contract's OutgoingCard API) at the
// end of a thread in a real ReaderPane, with a real SendToast as the pill. Each step lands once,
// after a reference animator of 0.9 of its time and before one of 1.1, both started with it on
// the wall clock (the env line above); its animators take their time and curve from
// Theme.spring; when it lands no motion of the part runs, every holdReader on has had its off,
// and the card shows its record (no pins, opacity 1, card y 0, no veil). A card that goes stays
// faded. The rise holds the still's status until the landing and the edge 372 ms more; a message
// that left during the rise keeps its status for the Sent moment, and one that failed keeps its
// look until restate brings the note with the glide to the page's new end. finish() puts each
// step at its end at once, and a card destroyed during a step lands it with no warning. The part
// shows only while its shell draws (a fade or the lift of the card itself draws nothing of it), and
// a rise closes only its own send's pill. Reduced motion makes no shell and crossfades in 200 ms.
Item {
    id: test
    readonly property bool busy: driver.busy
    // The host's time limit: these steps run longer than its default on a loaded machine.
    readonly property int timeout: 60000
    width: 1100
    height: 760

    // The contract's OutgoingCard, with its record's look set by the test (`live*`).
    component Outgoing: Item {
        id: out
        required property string key
        property var record: ({ key: out.key, phase: "sending", launchedAt: 1 })
        property var pinned: ({})
        property string liveStatus: "sending"
        property string liveEdge: "sending"
        property var liveBanner: null
        readonly property string status: pinned.status ?? liveStatus
        readonly property string edge: pinned.edge ?? liveEdge
        readonly property var banner: "banner" in pinned ? pinned.banner : liveBanner
        readonly property bool outgoingCard: true
        readonly property bool messageStackCard: false
        readonly property Item card: msg
        readonly property Item surface: msg.background
        readonly property Item content: msg.contentItem
        readonly property bool pageReady: true
        Layout.fillWidth: true
        implicitHeight: msg.height
        MessageCard {
            id: msg
            width: out.width
            height: implicitHeight
            from: "You"
            email: "to Lina, Omar, Sara"
            time: "09:44"
            sendStatus: out.status
            edge: out.edge
            viewport: pane.flickable
            // The contract's banner takes its place at once.
            instantMotion: true
            notice: out.banner ? bannerNote : null
            bodyComponent: Component {
                Label {
                    text: "Thursday is best for me; Friday also works. I can bring the projector."
                    style: Theme.text.body
                    color: Theme.fg
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
    Component {
        id: bannerNote
        Banner { tone: "danger"; text: "Gmail could not deliver to sara@example.com. Hyperbox kept the message in the Outbox." }
    }

    ReaderPane {
        id: pane
        anchors.fill: parent
        Repeater {
            model: 12
            MessageCard {
                required property int index
                Layout.fillWidth: true
                collapsed: true
                from: ["Lina Haddad", "Omar Farouk", "Sara Nabil"][index % 3]
                snippet: "Proposing Thursday 19 Nov for the offsite. Any conflicts?"
                time: "Fri"
            }
        }
        MessageCard {
            Layout.fillWidth: true
            from: "Lina Haddad"
            email: "to you, Omar, Sara"
            time: "08:31"
            bodyComponent: Component {
                Label { text: "OK, let us decide by Wednesday. Thursday or Friday?"; style: Theme.text.body; color: Theme.fg }
            }
        }
        // The reply box of a direct rise: a stand-in of the composer, under the card it answers.
        Rectangle {
            id: box
            visible: false
            Layout.fillWidth: true
            implicitHeight: 180
            radius: Theme.radiusLg
            color: Theme.surfaceCard
            Label { x: 18; y: 18; text: "Thursday is best for me; Friday also works."; style: Theme.text.body; color: Theme.fg }
        }
        Repeater {
            id: cards
            model: ListModel { id: cardsModel }
            delegate: Outgoing {}
        }
    }

    SendToast {
        id: toast
        parent: pane
    }
    // The pill's slot, as ComposeFlow has it: the Outbox Message its toast is about.
    Item {
        id: slot
        property real toastOutbox: -1
    }

    App.SendCardMotion {
        id: motion
        pane: pane
        onLanded: (key, step) => test.landed(motion, key, step)
        onHoldReader: (key, on) => test.held(key, on)
    }
    Component {
        id: reducedMaker
        App.SendCardMotion {
            id: reducedPart
            onLanded: (key, step) => test.landed(reducedPart, key, step)
            onHoldReader: (key, on) => test.held(key, on)
        }
    }
    property var reduced: null

    // ---- What the steps record ----

    // Landings, as "step@key", and the part's state at each.
    property var log: []
    // The references as they were at each landing: a later step reads them after its layout.
    property var timings: ({})
    function landed(part, key, step) {
        timings = Object.assign({}, timings, { [step + "@" + key]: {
            early: earlyEnd.running, took: Date.now() - startedAt, frame: frameGap
        } })
        log = log.concat([step + "@" + key])
        const card = cardOf(key)
        if (!part.busy && running(part).length) fail(step + " landed with motions running: " + running(part).join(", "))
        if ((holds[key] ?? 0) % 2 !== 0) fail(step + " landed with the reader held")
        if (!card || keep.includes(step) || step === "launch") return
        const pins = JSON.stringify(card.pinned)
        if (step === "removeCard" || step === "failedEdit") {
            if (card.opacity !== 0) fail(step + " left the card at opacity " + card.opacity)
        } else if (card.opacity !== 1 || card.card.y !== 0 || veiled(part, card)) {
            fail(step + " landed with the card at opacity " + card.opacity + ", y " + card.card.y + ", veiled " + veiled(part, card))
        }
        landedPins = pins
    }
    // Steps whose landing hands pins to the next step (checked by their own steps).
    property var keep: []
    property string landedPins: ""
    property var holds: ({})
    property var holdLog: []
    function held(key, on) {
        const n = holds[key] ?? 0
        if (on !== (n % 2 === 0)) fail("holdReader(" + key + ", " + on + ") out of pair")
        holds = Object.assign({}, holds, { [key]: n + 1 })
        holdLog = holdLog.concat([key + ":" + on + "@" + Date.now()])
    }
    function landings(entry) { return log.filter(e => e === entry).length }

    // ---- Reading the part ----

    function fail(what) { driver.fail(what) }
    function check(ok, what) { if (!ok) fail(what) }
    function internals(part) { return part.children.find(c => c.steps !== undefined) }
    function shellOf(part) {
        for (const layer of part.children)
            for (const c of layer.children)
                if (c instanceof Loader) return c.item
        return null
    }
    // The part's own motions that run: each running step's animators, and the shell.
    function running(part) {
        const out = []
        for (const s of Object.values(internals(part).steps))
            for (const m of s.motions) if (m.running) out.push(s.name + ":" + m)
        if (shellOf(part)?.running) out.push("shell")
        return out
    }
    // The page's own motions (a glide ends at its time; its animator says so a frame later).
    function paneMoving() { return pane.data.some(r => r instanceof Animation && r.running) }
    // The page's glide: restate measures the page first, so its time counts from the glide.
    property var glider: null
    property bool timeGlide: false
    Connections {
        target: test.glider
        function onRunningChanged() {
            if (!test.glider.running || !test.timeGlide) return
            test.timeGlide = false
            test.references(Theme.spring.smooth.duration)
        }
    }
    function motionsOf(part, key) { return internals(part).steps[key]?.motions ?? [] }
    // Both of the card's parts are hidden through hideSource.
    function veiled(part, card) {
        const veil = internals(part).veils.find(v => v.taken && v.card === card)
        return !!veil && veil.surface.sourceItem === card.surface && veil.surface.hideSource
            && veil.content.sourceItem === card.content && veil.content.hideSource
    }
    function cardOf(key) {
        for (let i = 0; i < cards.count; i++)
            if (cards.itemAt(i)?.key === key) return cards.itemAt(i)
        return null
    }
    // A new card at the end of the thread, adopted in the GUI step that inserts it.
    function insert(key, part) {
        cardsModel.append({ key })
        const card = cardOf(key)
        if (part) part.adopt(card.record, card)
        return card
    }
    function remove(key) {
        for (let i = 0; i < cardsModel.count; i++)
            if (cardsModel.get(i).key === key) return cardsModel.remove(i)
    }
    function endOfPage() {
        const f = pane.flickable
        return Math.max(f.originY, f.originY + f.contentHeight - f.height)
    }
    function toEnd() { pane.flickable.contentY = endOfPage() }
    function sameRect(a, b) { return Math.abs(a.x - b.x) < 0.5 && Math.abs(a.y - b.y) < 0.5 && Math.abs(a.width - b.width) < 0.5 && Math.abs(a.height - b.height) < 0.5 }

    // ---- References: landings come after 0.9 of a step's time and before 1.1 ----

    // The part lands on the GUI thread, so its references run there, on the same clock, and are
    // started before the step: in one tick they end first. A render-thread motion tells its end
    // a frame later, and frames stretch on a loaded machine: the late bound adds the two longest
    // frames seen since the step started.
    property real tick: 0
    NumberAnimation { id: earlyEnd; target: test; property: "tick"; from: 0; to: 1 }
    NumberAnimation { id: earlyEnd2; target: test; property: "tick"; from: 0; to: 1 }
    property int frames: 0
    // The longest stall of frames or of the GUI thread's animation ticks since the step started:
    // a loaded machine stops the whole test now and then.
    property real pulse: 0
    property real lastPulse: 0
    NumberAnimation { id: pulsing; target: test; property: "pulse"; from: 0; to: 1; duration: 60000 }
    onPulseChanged: {
        const now = Date.now()
        if (lastPulse > 0) {
            frameGap = Math.max(frameGap, now - lastPulse)
            frameGap2 = Math.max(frameGap2, now - lastPulse)
        }
        lastPulse = now
    }
    property real frameGap: 0
    property real frameGap2: 0
    property real lastSwap: 0
    Connections {
        target: test.Window.window
        function onFrameSwapped() {
            test.frames++
            const now = Date.now()
            if (test.lastSwap > 0) {
                test.frameGap = Math.max(test.frameGap, now - test.lastSwap)
                test.frameGap2 = Math.max(test.frameGap2, now - test.lastSwap)
            }
            test.lastSwap = now
        }
    }
    property real expected: 0
    property real expected2: 0
    // A short motion has a frame's grain, and frames stretch on a loaded machine: the window
    // stays at least three frames wide. The exact durations are read from the animators.
    function window(ms) { return Math.max(0.1 * ms, 50) }
    property real startedAt: 0
    property real startedAt2: 0
    function references(ms) {
        expected = ms
        startedAt = Date.now()
        frameGap = 0
        lastPulse = 0
        pulsing.restart()
        earlyEnd.stop()
        earlyEnd.duration = ms - window(ms)
        earlyEnd.start()
    }
    function references2(ms) {
        expected2 = ms
        startedAt2 = Date.now()
        frameGap2 = 0
        lastPulse = 0
        pulsing.restart()
        earlyEnd2.stop()
        earlyEnd2.duration = ms - window(ms)
        earlyEnd2.start()
    }
    function inTime(entry, what) {
        const at = timings[entry]
        const late = expected + window(expected) + 2 * at.frame
        check(!at.early, what + " came before " + Math.round(expected - window(expected)) + " ms (" + at.took + " ms)")
        check(at.took <= late, what + " came after " + Math.round(late) + " ms (" + at.took + " ms)")
    }
    function inTime2(what) {
        const took = Date.now() - startedAt2, late = expected2 + window(expected2) + 2 * frameGap2
        check(!earlyEnd2.running, what + " came before " + Math.round(expected2 - window(expected2)) + " ms (" + took + " ms)")
        check(took <= late, what + " came after " + Math.round(late) + " ms (" + took + " ms)")
    }
    // The hold's off, timed at the moment it comes.
    property real holdOffChecked: 0
    Connections {
        target: motion
        function onHoldReader(key, on) {
            if (key === "a" && !on) {
                test.inTime2("the reader's hold of the Sent moment")
                test.holdOffChecked += 1
            }
        }
    }

    // ---- The pill ----

    // A send's pill at the end of its window, as the flow shows it.
    function showPill(subject) {
        toast.retext("Sending “" + subject + "”", "send", "Undo", "", "Z")
        toast.countdownWindow = 10000
        toast.countdownLeft = 0
        toast.sendRecord = true
        toast.quietOpen()
    }
    property var goes: ({})
    function go(key) { return () => { goes = Object.assign({}, goes, { [key]: (goes[key] ?? 0) + 1 }); box.visible = false } }

    property real stepAt: 0
    property rect pillRect
    property string stillStatus: ""
    property real pageEnd: 0

    StepDriver {
        id: driver
        timeout: 6000
        steps: [
            { what: "motion on", then: () => Theme.motionScale = 1 },
            { what: "the thread lies out at its end", until: () => pane.flickable.contentHeight > pane.flickable.height,
              then: () => {
                  check(String(motion.parent).startsWith("QQuickOverlay"), "the part lies in the window's overlay")
                  check(motion.width === test.Window.window.width && motion.height === test.Window.window.height, "the part fills the overlay")
                  check(!motion.enabled, "the part takes no input")
                  test.glider = pane.data.find(r => r instanceof YAnimator) ?? null
                  test.toEnd()
              } },
            { what: "adopt veils a card inserted under the end, and empties its edge",
              then: () => {
                  const a = test.insert("a", motion)
                  check(test.veiled(motion, a), "adopt hides the card's surface and content through hideSource")
                  check(a.edge === "" && a.card.edge === "", "the card's light stays off while it is veiled")
                  check(!motion.busy, "adopt is no step")
              } },

            // A card that arrives
            { what: "arrive: a fade of 200 ms and 4 px on the snappy spring", then: () => {
                  const a = test.cardOf("a")
                  test.references(Theme.spring.snappy.duration)
                  motion.arrive(a.record, a)
                  const m = test.motionsOf(motion, "a")
                  const fade = m.find(x => x instanceof OpacityAnimator), slide = m.find(x => x instanceof YAnimator)
                  check(motion.busy, "a step runs")
                  check(!motion.visible, "the part draws nothing for a fade of the card itself: it stays hidden")
                  check(!test.veiled(motion, a) && a.opacity === 0, "the card shows at opacity 0 in the same step")
                  check(fade?.duration === 200 && fade.from === 0 && fade.to === 1 && fade.target === a, "the OutgoingCard fades in over 200 ms")
                  check(slide?.duration === Theme.spring.snappy.duration && slide.from === 4 && slide.to === 0 && slide.target === a.card
                        && JSON.stringify(slide.easing.bezierCurve) === JSON.stringify(Theme.spring.snappy.curve), "the card settles from 4 px on the snappy spring")
              } },
            { what: "arrive lands", until: () => test.landings("arrive@a") === 1, then: () => {
                  test.inTime("arrive@a", "arrive")
                  check(!motion.busy, "no step runs")
                  check(test.landedPins === "{}", "the card shows its record, pins " + test.landedPins)
              } },

            // A banner comes at the reader's end
            { what: "the reader at its end", then: () => test.toEnd() },
            { what: "restate: a banner came at the end and the page glides to its new end", then: () => {
                  const a = test.cardOf("a")
                  test.pageEnd = test.endOfPage()
                  a.liveStatus = "failed"
                  a.liveEdge = "failed"
                  a.liveBanner = { kind: "rejected" }
                  test.timeGlide = true
                  motion.restate(a.record, a, true)
                  check(JSON.stringify(a.pinned) === "{}", "restate shows the record at once")
              } },
            { what: "restate lands at the new end", until: () => test.landings("restate@a") === 1, timeout: 3000, then: () => {
                  check(!test.timeGlide, "the page glided")
                  check(test.glider.duration === Theme.spring.smooth.duration
                        && JSON.stringify(test.glider.easing.bezierCurve) === JSON.stringify(Theme.spring.smooth.curve), "the glide runs on the smooth spring")
                  test.inTime("restate@a", "restate with a glide")
                  check(test.endOfPage() > test.pageEnd + 20, "the banner made the page taller")
                  check(Math.abs(pane.flickable.contentY - test.endOfPage()) < 0.5, "the reader is at the new end")
              } },
            { what: "the glide ends with the step", until: () => !test.paneMoving(), timeout: 100,
              then: () => check(pane.flickable.contentItem.children[0].y === 0, "the page is in its place") },

            // The Sent moment
            { what: "sentCard: Sent, the seal and the lift", then: () => {
                  const a = test.cardOf("a")
                  a.liveStatus = "time"
                  a.liveEdge = ""
                  a.liveBanner = null
                  a.record = { key: "a", phase: "sent", launchedAt: 1 }
                  test.references(1900)
                  test.references2(Theme.spring.bouncy.duration)
                  motion.sentCard(a.record, a)
                  check(a.status === "sent" && a.edge === "sent", "the status says Sent and the light seals, got " + a.status + ", " + a.edge)
                  check(test.holds["a"] === 1, "the reader holds for the seal and the lift")
                  check(motion.busy && !motion.visible, "the Sent moment draws nothing of the part: it stays hidden")
                  const m = test.motionsOf(motion, "a")
                  const lift = m.find(x => x instanceof SequentialAnimation)
                  const up = Math.round(0.3 * Theme.spring.bouncy.duration)
                  check(lift && lift.animations[0].duration === up && lift.animations[0].to === -2 && lift.animations[0].target === a.card
                        && lift.animations[1].duration === Theme.spring.bouncy.duration - up && lift.animations[1].to === 0,
                        "the card lifts 2 px over " + up + " ms and settles over the rest, linear")
                  check(m.some(x => x instanceof PauseAnimation && x.duration === 1900), "the time shows after 1900 ms")
              } },
            { what: "the hold ends with the lift", until: () => test.holdOffChecked === 1, timeout: 2000,
              then: () => check(test.cardOf("a").status === "sent", "Sent stays after the lift") },
            { what: "the time shows and sentCard lands", until: () => test.landings("sentCard@a") === 1, timeout: 3000, then: () => {
                  test.inTime("sentCard@a", "the Sent moment")
                  check(test.cardOf("a").status === "time" && test.landedPins === "{}", "the time shows: the card shows its record")
              } },

            // A card that goes
            { what: "removeCard: a fade of 200 ms", then: () => {
                  const a = test.cardOf("a")
                  test.references(200)
                  motion.removeCard({ key: "a" }, a)
              } },
            { what: "removeCard lands with the card faded", until: () => test.landings("removeCard@a") === 1, then: () => {
                  test.inTime("removeCard@a", "removeCard")
                  test.remove("a")
              } },

            // Edit on a failed card
            { what: "failedEdit: a card that shows fades out in 200 ms", then: () => {
                  const b = test.insert("b", null)
                  b.liveStatus = "failed"
                  test.references(200)
                  motion.failedEdit(b.record, b)
              } },
            { what: "failedEdit lands", until: () => test.landings("failedEdit@b") === 1, then: () => {
                  test.inTime("failedEdit@b", "failedEdit")
                  test.remove("b")
                  box.visible = true
              } },

            // finish() during a direct rise. The untimed rises come first: the shell's first frames
            // build its shader, which stalls a software renderer's frames.
            { what: "the box at the reader's end", then: () => test.toEnd() },
            { what: "its card comes in", then: () => test.insert("d", motion) },
            { what: "a direct rise starts", then: () => {
                  const d = test.cardOf("d")
                  motion.directRise(d.record, d, box, true, test.go("d"))
              } },
            { what: "finish() during the shell", until: () => test.shellOf(motion)?.running === true, layout: false, then: () => {
                  motion.finish()
                  const d = test.cardOf("d")
                  check(test.landings("directRise@d") === 1, "finish() lands the step at once")
                  check(test.goes["d"] === 1, "the composer went once")
                  check(!test.shellOf(motion).running && !test.shellOf(motion).visible, "no shell shows")
                  check(!test.veiled(motion, d) && d.opacity === 1 && JSON.stringify(d.pinned) === "{}", "the card shows its record")
                  check(!motion.busy && test.running(motion).length === 0, "nothing runs")
                  test.remove("d")
                  box.visible = true
              } },

            // A card destroyed during a step
            { what: "its card comes in", then: () => {
                  test.toEnd()
                  test.insert("f", motion)
              } },
            { what: "a direct rise whose card goes", then: () => {
                  const f = test.cardOf("f")
                  motion.directRise(f.record, f, box, false, test.go("f"))
              } },
            { what: "the card goes while the shell runs", until: () => test.shellOf(motion)?.running === true, layout: false,
              then: () => test.remove("f") },
            { what: "the step lands, leaving the dead card alone", until: () => test.landings("directRise@f") === 1, then: () => {
                  check(!motion.busy && test.goes["f"] === 1, "the step ended, the composer went once")
                  box.visible = true
              } },

            // Undo send off: the box rises into the card
            { what: "the box at the reader's end", then: () => test.toEnd() },
            { what: "the card comes in veiled at the ack", then: () => test.insert("c", motion) },
            { what: "directRise: the box rises into the card", then: () => {
                  const c = test.cardOf("c")
                  test.pillRect = box.mapToItem(test, 0, 0, box.width, box.height)
                  test.references(Theme.spring.shell.duration + Math.round(0.6 * Theme.spring.smooth.duration))
                  motion.directRise(c.record, c, box, true, test.go("c"))
                  check(test.holds["c"] === 1, "the reader holds while the shell carries the card")
                  check(c.status === "sending" && c.edge === "", "the card keeps its status and an empty edge, got " + c.status + ", " + c.edge)
                  check(!test.goes["c"], "the composer goes in the go frame, not in the call")
              } },
            { what: "the shell carries the box to the card", until: () => test.shellOf(motion)?.running === true, layout: false, then: () => {
                  const c = test.cardOf("c"), shell = test.shellOf(motion)
                  check(test.goes["c"] === 1, "go() ran once, in the go frame")
                  check(test.veiled(motion, c), "the card stays veiled under the shell")
                  check(shell.spring === Theme.spring.shell && shell.outgoingPlace === "scaleWidth" && shell.incomingPlace === "topLeft",
                        "the shell runs on the shell spring, the box scaled with its width, the card at its own size")
                  check(shell.fromRadius === Theme.radiusLg && shell.toRadius === Theme.radiusLg && shell.fromLevel === Theme.shadow.card
                        && shell.toLevel === Theme.shadow.card && shell.toColor === Theme.surfaceCard, "the card's look at both ends")
                  check(shell.outgoingWindow.x === 0 && shell.outgoingWindow.y === 0.25 && shell.incomingWindow.x === 0.18 && shell.incomingWindow.y === 0.5,
                        "the box goes by 0.25 and the card comes over 0.18 to 0.50")
                  const to = c.card.mapToItem(shell.parent, 0, 0, c.card.width, c.card.height)
                  check(test.sameRect(shell.to, to), "the shell ends on the card's place: " + shell.to + " vs " + to)
              } },
            { what: "the card shows at the landing, its light 372 ms later", until: () => !test.veiled(motion, test.cardOf("c")), layout: false, then: () => {
                  const c = test.cardOf("c")
                  check(c.pinned.edge === "" && c.pinned.status === undefined, "after the landing the status shows the record and the edge waits, pins " + JSON.stringify(c.pinned))
                  check(test.holds["c"] === 2, "the reader is free from the landing")
                  check(!test.shellOf(motion).visible, "the shell went in the same step")
              } },
            { what: "directRise lands", until: () => test.landings("directRise@c") === 1, then: () => {
                  test.inTime("directRise@c", "directRise")
                  check(!test.paneMoving() && pane.flickable.contentItem.children[0].y === 0, "the glide ended with the shell")
                  check(test.cardOf("c").edge === "sending", "the light comes")
                  check(Math.abs(pane.flickable.contentY - test.endOfPage()) < 0.5, "the reader is at its new end")
                  test.remove("c")
                  box.visible = true
              } },

            // The pill rises into the card, at the reader's end
            { what: "the reader at its end, the pill shows", then: () => {
                  box.visible = false
                  test.toEnd()
                  test.showPill("Re: Q4 offsite: which day?")
                  test.insert("g", motion)
              } },
            { what: "the pill has drawn its first frames", until: () => toast.opened, then: () => test.frames = 0 },
            { what: "launch: the plane leaves and the track fades; lands at 200 ms", until: () => { test.Window.window.update(); return test.frames >= 3 }, then: () => {
                  const g = test.cardOf("g")
                  test.references(200)
                  motion.launch(g.record, toast)
              } },
            { what: "launch lands", until: () => test.landings("launch@g") === 1, then: () => {
                  test.inTime("launch@g", "launch")
                  const g = test.cardOf("g")
                  test.stillStatus = g.status
                  test.pillRect = toast.contentItem.mapToItem(test, 0, 0, toast.contentItem.width, toast.contentItem.height)
                  test.references(Theme.spring.shell.duration + Math.round(0.6 * Theme.spring.smooth.duration))
                  motion.rise(g.record, g, toast, true)
                  check(test.holds["g"] === 1, "the reader holds while the shell carries the card")
                  check(g.pinned.edge === "" && g.pinned.status === test.stillStatus && g.pinned.carried === true, "the still's look is pinned")
              } },
            { what: "the shell carries the pill to the card", until: () => test.shellOf(motion)?.running === true, layout: false, then: () => {
                  const g = test.cardOf("g"), shell = test.shellOf(motion)
                  check(motion.visible, "the part shows while its shell draws")
                  check(!toast.surfaceShown, "the pill's surface is the shell's now")
                  check(shell.fromRadius === Theme.radiusXl && shell.toRadius === Theme.radiusLg, "radius 16 to 12")
                  check(shell.fromLevel === Theme.shadow.popover && shell.toLevel === Theme.shadow.card
                        && shell.fromColor === Theme.surfaceRaised && shell.toColor === Theme.surfaceCard, "raised to card, popover to card")
                  check(shell.outgoingPlace === "topLeft" && shell.incomingPlace === "topLeft", "both contents at their own size from the top left")
                  const from = toast.contentItem.mapToItem(shell.parent, 0, 0, toast.contentItem.width, toast.contentItem.height)
                  check(test.sameRect(shell.from, from), "the shell starts on the pill: " + shell.from + " vs " + from)
                  check(Math.abs(pane.flickable.contentY - test.endOfPage()) < 0.5, "the page went to its new end, and glides")
                  const to = g.card.mapToItem(shell.parent, 0, 0, g.card.width, g.card.height)
                  check(test.sameRect(shell.to, to), "the shell ends on the card's place: " + shell.to + " vs " + to)
              } },
            { what: "at the landing the pill is gone and the card shows", until: () => !test.veiled(motion, test.cardOf("g")), layout: false, then: () => {
                  const g = test.cardOf("g")
                  check(!toast.visible && toast.surfaceShown, "the pill closed with its surface back")
                  check(g.pinned.edge === "" && g.pinned.status === undefined, "the status shows the record, the edge waits")
              } },
            { what: "rise lands", until: () => test.landings("rise@g") === 1, then: () => {
                  test.inTime("rise@g", "rise")
                  check(!test.paneMoving() && pane.flickable.contentItem.children[0].y === 0, "the glide ended with the shell")
                  check(test.cardOf("g").edge === "sending", "the light comes")
                  test.remove("g")
              } },

            // A rise whose pill another send takes on the way (the countdown of the next reply to
            // the thread, in the same words): that pill stays.
            { what: "a send's pill, at the reader's end", then: () => {
                  test.toEnd()
                  test.showPill("Re: Q4 offsite: which day?")
                  slot.toastOutbox = 31
                  test.insert("p", motion)
              } },
            { what: "it rises", until: () => toast.opened, then: () => {
                  const p = test.cardOf("p")
                  motion.rise(Object.assign({}, p.record, { outbox: 31, slot: slot }), p, toast, true)
              } },
            { what: "the next send takes the pill while the shell runs", until: () => test.shellOf(motion)?.running === true, layout: false,
              then: () => slot.toastOutbox = 32 },
            { what: "the rise lands; the next send's pill stays", until: () => test.landings("rise@p") === 1, then: () => {
                  check(toast.visible && toast.surfaceShown, "the next send's pill shows")
                  test.remove("p")
                  toast.close()
              } },
            { what: "that pill closes", until: () => !toast.visible },

            // A message that left during the rise: its status waits for the Sent moment
            { what: "the pill again", then: () => {
                  test.toEnd()
                  test.showPill("Re: Q4 offsite: which day?")
                  test.insert("h", motion)
              } },
            { what: "a rise whose message leaves on the way", until: () => toast.opened, then: () => {
                  const h = test.cardOf("h")
                  test.keep = ["rise"]
                  motion.rise(h.record, h, toast, true)
              } },
            { what: "the message leaves while the shell runs", until: () => test.shellOf(motion)?.running === true, layout: false, then: () => {
                  const h = test.cardOf("h")
                  h.record = { key: "h", phase: "sent", launchedAt: 1 }
                  h.liveStatus = "time"
                  h.liveEdge = ""
                  test.references(Theme.spring.shell.duration)
              } },
            { what: "the rise lands at the landing, its status kept", until: () => test.landings("rise@h") === 1, then: () => {
                  const h = test.cardOf("h")
                  check(h.status === "sending" && h.edge === "", "the time and the light wait for the Sent moment, got " + h.status + ", " + h.edge)
                  test.keep = []
                  motion.sentCard(h.record, h)
                  check(h.status === "sent" && h.edge === "sent", "the Sent moment takes the pins")
              } },
            { what: "the Sent moment lands", until: () => test.landings("sentCard@h") === 1, timeout: 3000, then: () => {
                  test.remove("h")
                  test.toEnd()
                  test.showPill("Re: Q4 offsite: which day?")
                  test.insert("k", motion)
              } },

            // A message that fails during the rise: its note waits for the next step, which glides
            { what: "a rise whose message fails on the way", until: () => toast.opened, then: () => {
                  const k = test.cardOf("k")
                  test.keep = ["rise"]
                  motion.rise(k.record, k, toast, true)
              } },
            { what: "the server refuses it while the shell runs", until: () => test.shellOf(motion)?.running === true, layout: false, then: () => {
                  const k = test.cardOf("k")
                  k.record = { key: "k", phase: "failed", launchedAt: 1 }
                  k.liveStatus = "failed"
                  k.liveEdge = "failed"
                  k.liveBanner = { kind: "rejected" }
              } },
            { what: "the rise lands at the landing, its look kept", until: () => test.landings("rise@k") === 1, then: () => {
                  const k = test.cardOf("k")
                  check(k.status === "sending" && k.banner === null && k.edge === "", "the note waits for the next step, got " + k.status + ", " + JSON.stringify(k.banner) + ", " + k.edge)
                  test.keep = []
                  test.pageEnd = test.endOfPage()
                  test.timeGlide = true
                  motion.restate(k.record, k, true)
                  check(k.status === "failed" && k.banner !== null && k.edge === "failed", "restate shows the record")
              } },
            { what: "the note comes with the glide to the new end", until: () => test.landings("restate@k") === 1, timeout: 3000, then: () => {
                  check(!test.timeGlide, "the page glided")
                  check(test.endOfPage() > test.pageEnd + 20 && Math.abs(pane.flickable.contentY - test.endOfPage()) < 0.5, "the reader keeps its new end")
                  test.remove("k")
                  box.visible = true
                  test.toEnd()
              } },

            // The shell carries one card at a time: a rise asked for meanwhile comes with a fade
            { what: "two cards come in", then: () => {
                  test.insert("m", motion)
                  test.insert("n", motion)
              } },
            { what: "the box rises into one", then: () => {
                  const m = test.cardOf("m")
                  motion.directRise(m.record, m, box, false, test.go("m"))
                  test.showPill("Re: Q4 offsite: which day?")
              } },
            { what: "the other rises from the pill while the shell runs", until: () => test.shellOf(motion)?.running === true && toast.opened, layout: false,
              then: () => {
                  const n = test.cardOf("n")
                  test.references(200)
                  motion.rise(n.record, n, toast, false)
                  check(test.shellOf(motion).running, "the shell keeps its card")
              } },
            { what: "it comes with a 200 ms fade, and the box's card lands too",
              until: () => test.landings("rise@n") === 1 && test.landings("directRise@m") === 1, timeout: 3000, then: () => {
                  test.inTime("rise@n", "the rise that found the shell busy")
                  check(!toast.visible, "its pill went")
                  for (const key of ["m", "n"]) {
                      const c = test.cardOf(key)
                      check(c.opacity === 1 && !test.veiled(motion, c) && JSON.stringify(c.pinned) === "{}", "card " + key + " shows its record")
                  }
                  test.remove("m")
                  test.remove("n")
                  box.visible = false
                  Theme.motionScale = 0
              } },

            // Reduced motion
            { what: "reduced motion: a part made now", then: () => test.reduced = reducedMaker.createObject(test, { pane: pane }) },
            { what: "a part made at reduced motion has no shell", then: () => {
                  check(test.shellOf(test.reduced) === null, "no SendShell is made at reduced motion")
                  const i = test.insert("i", test.reduced)
                  test.references(200)
                  test.reduced.arrive(i.record, i)
                  // Its motions, but the clock it lands on.
                  const moves = test.motionsOf(test.reduced, "i").filter(m => !(m instanceof PauseAnimation))
                  check(moves.length === 1 && moves[0] instanceof OpacityAnimator && moves[0].duration === 200
                        && moves[0].easing.type === Easing.Linear, "only a linear 200 ms fade")
              } },
            { what: "arrive crossfades", until: () => test.landings("arrive@i") === 1, then: () => {
                  test.inTime("arrive@i", "a reduced arrive")
                  test.remove("i")
                  box.visible = true
                  test.toEnd()
              } },
            { what: "its card comes in", then: () => test.insert("j", test.reduced) },
            { what: "a reduced direct rise crossfades the box into the card", then: () => {
                  const j = test.cardOf("j")
                  test.references(200)
                  test.reduced.directRise(j.record, j, box, true, test.go("j"))
              } },
            { what: "the reduced direct rise lands", until: () => test.landings("directRise@j") === 1, then: () => {
                  test.inTime("directRise@j", "a reduced direct rise")
                  check(test.goes["j"] === 1, "the composer went once")
                  check(test.shellOf(test.reduced) === null, "still no shell")
                  test.remove("j")
                  test.reduced.destroy()
                  Theme.motionScale = 1
              } },
        ]
    }
}
