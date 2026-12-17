// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtQuick
import QtTest
import Hyperbox.Ui
import "../../qml" as App
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. SendPillMotion, the send pill's motions, on a real SendToast with
// fake sends and the flow's side of a slot (as ComposeFlow has it):
// - enter: the countdown pill comes in on the snappy spring;
// - retext: a new sentence through one shell on the quick spring, with the pill's own surface and
//   words under it and the rim's light after it; the same words start only the light;
// - sentPill: the seal and "Sent “x”" with its drawn check, then out in place after 2.4 s, which
//   a hover holds, also when its motion lands late; failPill: the error tone, Open Outbox and the
//   failed rim, with an error toast's life; queuedPill: Undo and a dim light;
// - leave (160 ms, a 200 ms fade when removed), jump (no motion, no landed) and finish();
// - another toast that takes the slot ends a step; reduced motion is a 200 ms cross-fade;
// - a compose window's part keeps its error pill, ends the window's send 1.2 s after Sent, and
//   ends its own step when the window resizes.
// Each step lands once, screen readers hear each new sentence once, nothing of the part runs after
// it lands, and the part shows only while it draws (a pill that comes in or leaves moves its own
// card). A motion still runs at 0.9 of its time and has ended by 1.1 of it plus the stalls of the
// test's software renderer (the env line puts both threads on the wall clock).
Item {
    id: test
    width: 1000
    height: 640
    readonly property bool busy: driver.busy
    // The host's own limit: the pills stay their time (2.4 s, 4 s), and a hover holds one.
    readonly property int timeout: 60000

    function check(ok, what) {
        if (!ok) console.error("FAIL: " + what)
    }

    // The flow's side of the main window's slot: what a send's pill says, and the slot's state.
    Item {
        id: flow
        readonly property var toast: pill
        property real toastOutbox: -1
        property bool pillShown: false
        property var toastAction: null
        property var undoAction: null
        property var finishedSlots: []

        function pillContent(r, target) {
            const subject = "“" + r.subject + "”"
            if (target === "sending") return { message: "Sending " + subject, icon: "send", action: "", kbd: "", tone: "", undo: false, act: null }
            if (target === "queued") return { message: "Queued " + subject + " until you are back online", icon: "clock", action: "Undo", kbd: "Z", tone: "", undo: true, act: () => {} }
            if (target === "failed") return { message: "Gmail rejected " + subject, icon: "alert", action: r.slot === flow ? "Open Outbox" : "Edit", kbd: "", tone: "error", undo: false, act: () => {} }
            return { message: "Sent " + subject, icon: "check", action: r.slot === flow ? "View" : "", kbd: "", tone: "", undo: false, act: () => {} }
        }
        function retextSlot(slot, r, content) {
            const toast = slot.toast
            slot.pillShown = true
            slot.toastOutbox = r.outbox
            slot.toastAction = content.action !== "" ? content.act : null
            slot.undoAction = content.undo ? content.act : null
            toast.countdown = false
            toast.countdownLeft = -1
            toast.errorLine = content.tone === "error"
            toast.sendRecord = content.tone !== "error" || slot !== flow
            if (toast.visible) {
                toast.retext(content.message, content.icon, content.action, content.tone, content.kbd)
                return
            }
            toast.tone = content.tone
            toast.message = content.message
            toast.icon = content.icon
            toast.action = content.action
            toast.kbd = content.kbd
            toast.quietOpen()
        }
        function showPill(r, quiet) {
            const toast = r.slot.toast
            r.slot.pillShown = true
            r.slot.toastOutbox = r.outbox
            toast.tone = ""
            toast.errorLine = false
            toast.message = "Sending “" + r.subject + "”"
            toast.icon = "send"
            toast.action = "Undo"
            toast.kbd = "Z"
            toast.countdownWindow = 10000
            toast.countdownLeft = 9000
            toast.sendRecord = true
            if (quiet) toast.quietOpen()
            else toast.open()
        }
        function finishSent(win) { finishedSlots = finishedSlots.concat([win]) }
    }
    readonly property var send: ({ key: 1, outbox: 11, slot: flow, subject: "Car for Friday" })
    readonly property var other: ({ key: 2, outbox: 12, slot: flow, subject: "Q4 offsite" })
    readonly property var windowSend: ({ key: 3, outbox: 13, slot: win, subject: "Lease renewal" })

    Rectangle {
        anchors.fill: parent
        color: Theme.canvas
    }
    Item {
        anchors.fill: parent
        SendToast {
            id: pill
            onAnnounced: text => {
                test.spoken++
                test.lastSpoken = text
            }
            onRetexted: test.startTiming()
        }
    }
    App.SendPillMotion {
        id: motion
        flow: flow
        onLanded: (key, step) => test.landings = test.landings.concat([key + " " + step])
    }

    // A compose window's slot and its own part. It shows for its own steps only.
    Window {
        id: win
        readonly property var toast: winPill
        property real toastOutbox: -1
        property bool pillShown: false
        property var toastAction: null
        property var undoAction: null
        width: 520
        height: 400
        color: Theme.surfaceRaised
        Item {
            anchors.fill: parent
            SendToast {
                id: winPill
                onRetexted: test.startTiming()
            }
        }
        App.SendPillMotion {
            id: winMotion
            windowMode: true
            flow: flow
            onLanded: (key, step) => test.landings = test.landings.concat([key + " " + step])
        }
    }

    property var landings: []
    property real resizedAt: 0
    property real lateAt: 0
    property int spoken: 0
    property string lastSpoken
    // The landings and words before a step.
    property int landed0: 0
    property int spoken0: 0
    function mark() {
        landed0 = landings.length
        spoken0 = spoken
    }
    function landedSince() { return landings.slice(landed0) }

    // References for the timing: a motion still runs at 0.9 of its time (40 ms off at least, a
    // frame of a busy machine can take 30 ms), noted by a reference animator as it ends, and it has
    // ended by 1.1 of its time plus twice the longest stall of the frames and the GUI thread since
    // it started: a software renderer builds a shader for each new state of a texture for seconds
    // (each Sent, each pill that leaves), and the GUI thread waits for it. A step that starts when
    // the pill takes its new words starts its references then (`timing`, a list).
    Item { id: anchor }
    property var early: ({})
    // By name: "<took> ms of <limit>" once the motion has ended.
    property var late: ({})
    property var started: ({})
    property var limits: ({})
    property var stalls: ({})
    property var watched: ({})
    property real lastPoll: 0
    property var timing: null
    function reference(name, ms, running) {
        const margin = Math.max(0.1 * ms, 40)
        const ref = Qt.createQmlObject(`import QtQuick; OpacityAnimator { from: 1; to: 1; duration: ${Math.round(ms - margin)} }`, test)
        ref.target = anchor
        ref.finished.connect(() => test.early[name] = running())
        delete test.late[name]
        test.started[name] = Date.now()
        test.limits[name] = ms + margin
        test.stalls[name] = 0
        test.watched = Object.assign({}, test.watched, { [name]: running })
        test.lastPoll = Date.now()
        ref.start()
    }
    // Each frame and each tick: the stalls, and the motions that ended.
    function poll() {
        const now = Date.now()
        const watching = Object.assign({}, watched)
        for (const name of Object.keys(watching)) {
            stalls[name] = Math.max(stalls[name], now - lastPoll)
            if (watching[name]()) continue
            late[name] = (now - started[name]) + " ms of " + Math.round(limits[name]) + " + 2 × " + stalls[name]
            delete watching[name]
        }
        lastPoll = now
        if (Object.keys(watching).length !== Object.keys(watched).length) watched = watching
    }
    Timer { interval: 5; repeat: true; running: Object.keys(test.watched).length > 0; onTriggered: test.poll() }
    Connections {
        target: test.Window.window
        enabled: Object.keys(test.watched).length > 0
        function onFrameSwapped() { test.poll() }
    }
    function startTiming() {
        const all = timing ?? []
        timing = null
        for (const t of all)
            reference(t.name, t.ms, t.running)
    }
    function timed(name) { return early[name] !== undefined && late[name] !== undefined }
    function onTime(name) {
        return early[name] === true && parseFloat(late[name]) <= limits[name] + 2 * stalls[name]
    }

    function find(item, pred) {
        if (pred(item)) return item
        for (const child of item.children) {
            const found = find(child, pred)
            if (found) return found
        }
        return null
    }
    function shells(part) {
        const all = []
        for (const child of part.children)
            if (child.outgoingWindow !== undefined) all.push(child)
        return all
    }
    function shellOf(part) { return shells(part).find(s => Qt.colorEqual(s.toColor, Theme.surfaceRaised)) }
    function seals(part) { return shells(part).filter(s => Qt.colorEqual(s.toColor, "transparent")) }
    // What of the part still moves: its animations and its shells.
    function moving(part) {
        const out = []
        for (const object of part.data)
            if (object.running === true && object.loops !== undefined) {
                const kinds = []
                for (const a of object.animations ?? []) kinds.push(String(a).split("(")[0])
                out.push(String(object).split("(")[0] + "[" + kinds.join(",") + "]")
            }
        for (const shell of shells(part))
            if (shell.running) out.push("shell")
        return out
    }
    function near(a, b) { return Math.abs(a - b) < 1e-6 }
    function sameCurve(a, b) { return a.length === b.length && Array.from(a).every((v, i) => test.near(v, b[i])) }
    // The part's entrance (to opacity 1) or exit (to 0): its opacity and Y animators.
    function pairOf(part, opacity) {
        for (const object of part.data) {
            const all = object.animations
            if (all?.length === 2 && String(all[0]).startsWith("QQuickOpacityAnimator") && String(all[1]).startsWith("QQuickYAnimator")
                && all[0].to === opacity)
                return all
        }
        return []
    }

    StepDriver {
        id: driver
        windows: [win]
        timeout: 5000
        steps: [
            { what: "the countdown pill comes in", until: () => motion.parent === motion.overlay, then: () => {
                Theme.motionScale = 1
                check(winMotion.parent === winMotion.overlay && motion.overlay !== winMotion.overlay,
                      "each part sits over the toasts of its own window")
                test.mark()
                test.reference("enter", Theme.spring.snappy.duration, () => motion.busy)
                motion.enter(test.send, pill)
                check(pill.visible && pill.contentItem.opacity === 0 && pill.contentItem.y === 8, "it starts clear, 8 px down")
                check(motion.busy, "the part is busy while the pill comes in")
                check(!motion.visible, "the pill moves its own card: the part draws nothing and stays hidden")
            } },
            { what: "in on the snappy spring", until: () => test.landedSince().length > 0 && test.timed("enter"), then: () => {
                check(test.onTime("enter"), `it lands with the snappy spring: ${test.early.enter} ${test.late.enter}`)
                check(JSON.stringify(test.landedSince()) === '["1 enter"]', "one landing: " + test.landedSince())
                check(pill.contentItem.opacity === 1 && pill.contentItem.y === 0, "at rest")
                const [fade, rise] = test.pairOf(motion, 1)
                const snappy = Theme.spring.snappy
                check(fade?.duration === snappy.duration && rise?.duration === snappy.duration && rise?.from === 8 && rise?.to === 0
                      && test.sameCurve(fade.easing.bezierCurve, snappy.curve) && test.sameCurve(rise.easing.bezierCurve, snappy.curve),
                      "opacity and 8 px up, both on the snappy spring")
                check(test.spoken - test.spoken0 === 1, "heard once: " + (test.spoken - test.spoken0))
                check(test.moving(motion).length === 0, "nothing runs after the landing: " + test.moving(motion))
                test.mark()
                test.timing = [{ name: "retext", ms: Theme.spring.quick.duration, running: () => motion.busy }]
                motion.retext(test.send, pill, "sending")
                check(test.shellOf(motion).visible && !pill.surfaceShown, "the shell covers the pill while its words are taken")
            } },
            { what: "the shell carries the pill to its new width", layout: false,
              until: () => pill.message === "Sending “Car for Friday”" && test.shellOf(motion).to.width !== test.shellOf(motion).from.width, then: () => {
                const shell = test.shellOf(motion)
                const d = Motion.springAt("quick", 0.9), span = Theme.spring.quick.duration
                check(shell.visible && shell.running && !pill.surfaceShown, "the shell runs over the pill's hidden surface")
                check(motion.visible, "the part shows while its shell draws")
                check(shell.spring === Theme.spring.quick && shell.outgoingPlace === "topLeft" && shell.incomingPlace === "topLeft",
                      "the quick spring, the words at the top left")
                check(test.near(shell.outgoingWindow.x, (d - 100) / span) && test.near(shell.outgoingWindow.y, d / span)
                      && test.near(shell.incomingWindow.x, (d - 80) / span) && test.near(shell.incomingWindow.y, (d + 80) / span),
                      `the old words go over d - 100 … d and the new come over d - 80 … d + 80: ${shell.outgoingWindow} ${shell.incomingWindow}`)
                check(Math.abs(shell.from.x + shell.from.width / 2 - shell.to.x - shell.to.width / 2) <= 1 && shell.from.height === shell.to.height
                      && shell.from.width !== shell.to.width, `the same center and height, a new width: ${shell.from} → ${shell.to}`)
                check(pill.edge === "", "no light while the shell runs")
                check(test.seals(motion).every(s => !s.visible), "no seal for a sending pill")
            } },
            { what: "it lands on the quick spring", until: () => test.landedSince().length > 0 && test.timed("retext"), then: () => {
                check(test.onTime("retext"), `the quick spring: ${test.early.retext} ${test.late.retext}`)
                check(JSON.stringify(test.landedSince()) === '["1 retext"]', "one landing: " + test.landedSince())
                check(pill.surfaceShown && !test.shellOf(motion).visible, "the pill's own surface takes over")
                check(pill.edge === "sending", "then the sheen: " + pill.edge)
                check(test.spoken - test.spoken0 === 1 && test.lastSpoken === "Sending “Car for Friday”", "heard once: " + test.lastSpoken)
                check(test.moving(motion).length === 0, "nothing runs after the landing: " + test.moving(motion))
                test.mark()
                motion.retext(test.send, pill, "sending")
                check(!test.shellOf(motion).visible, "the same words take no shell")
            } },
            { what: "the same words start only the light", until: () => test.landedSince().length > 0, then: () => {
                check(test.spoken === test.spoken0 && pill.edge === "sending" && pill.surfaceShown, "nothing is heard again, the light stays")
                test.mark()
                test.timing = [{ name: "sent", ms: Theme.spring.quick.duration, running: () => motion.busy },
                               { name: "sentOut", ms: 2400 + 160, running: () => pill.visible }]
                motion.sentPill(test.send, pill)
            } },
            { what: "Sent: the seal and the check", layout: false, until: () => pill.message === "Sent “Car for Friday”", then: () => {
                check(test.seals(motion).length === 2 && test.seals(motion).every(s => s.visible && s.running), "the seal follows the shell's way")
                check(pill.glyph.name === "check" && pill.glyph.moving, "the check draws")
                check(pill.action === "View" && pill.edge === "", "View, and the light gave way to the seal")
            } },
            { what: "Sent lands", until: () => test.landedSince().length > 0 && test.timed("sent"), then: () => {
                check(test.onTime("sent"), `the quick spring: ${test.early.sent} ${test.late.sent}`)
                check(test.spoken - test.spoken0 === 1 && test.lastSpoken === "Sent “Car for Friday”", "heard once: " + test.lastSpoken)
                check(test.seals(motion).every(s => !s.visible) && pill.surfaceShown, "the seal is over")
                check(test.moving(motion).length === 0, "nothing of the part runs: " + test.moving(motion))
            } },
            { what: "the Sent pill leaves in place after 2.4 s", timeout: 4000, until: () => !pill.visible && test.timed("sentOut"), then: () => {
                check(test.onTime("sentOut"), `out after 2.4 s and 160 ms: ${test.early.sentOut} ${test.late.sentOut}`)
                check(JSON.stringify(test.landedSince()) === '["1 sentPill"]', "the pill's own leave lands nothing: " + test.landedSince())
                check(!motion.busy, "the part is done")
                test.mark()
                test.reference("failIn", Theme.spring.snappy.duration, () => motion.busy)
                // The pointer holds the error pill's own life while the test reads it.
                pill.forceState = "hover"
                motion.failPill(test.send, pill)
            } },
            { what: "not sent: a closed pill comes in with the error", until: () => test.landedSince().length > 0 && test.timed("failIn"), then: () => {
                check(test.onTime("failIn"), `in on the snappy spring: ${test.early.failIn} ${test.late.failIn}`)
                check(pill.error && pill.errorLine && pill.message === "Gmail rejected “Car for Friday”" && pill.action === "Open Outbox",
                      "the 40 px error tone with Open Outbox")
                check(pill.edge === "failed", "the failed rim: " + pill.edge)
                check(pill.timed && pill.escDismisses && pill.closeOnAction, "an error toast's life: 10 s, held by a hover, and Esc closes it")
                check(test.spoken - test.spoken0 === 1 && pill.contentItem.Accessible.role === Accessible.AlertMessage, "heard once, as an alert")
                check(test.shellOf(motion).outgoing.sourceItem === null, "the textures let the pill go after a frame")
                pill.forceState = ""
                test.mark()
                test.reference("leave", 160, () => motion.busy)
                motion.leave(test.send, pill, false)
                check(motion.busy && !motion.visible, "a pill that leaves moves its own card: the part stays hidden")
            } },
            { what: "it leaves in 160 ms", until: () => test.landedSince().length > 0 && test.timed("leave"), then: () => {
                check(test.onTime("leave"), `160 ms: ${test.early.leave} ${test.late.leave}`)
                check(!pill.visible && JSON.stringify(test.landedSince()) === '["1 leave"]', "closed, one landing")
                check(pill.edge === "", "the rim's light went with the pill")
                const [fade, drop] = test.pairOf(motion, 0)
                const out = [0.3, 0, 1, 1, 1, 1]
                check(fade?.duration === 160 && drop?.duration === 160 && drop?.to === 4
                      && test.sameCurve(fade.easing.bezierCurve, out) && test.sameCurve(drop.easing.bezierCurve, out),
                      "opacity and 4 px down over 160 ms on (0.3, 0, 1, 1)")
                test.mark()
                motion.queuedPill(test.send, pill)
            } },
            { what: "queued, with Undo and a dim light", until: () => test.landedSince().length > 0, then: () => {
                check(pill.message === "Queued “Car for Friday” until you are back online" && pill.icon === "clock" && pill.action === "Undo"
                      && pill.kbd === "Z" && !pill.error, "the clock, Undo and Z")
                check(pill.edge === "queued" && pill.sendRecord && !pill.timed, "a dim light; the part holds its time")
                test.mark()
                test.reference("removed", 200, () => motion.busy)
                motion.leave(test.send, pill, true)
            } },
            { what: "a send taken back fades in 200 ms", until: () => test.landedSince().length > 0 && test.timed("removed"), then: () => {
                check(test.onTime("removed"), `200 ms: ${test.early.removed} ${test.late.removed}`)
                check(!pill.visible, "closed")
                const [fade, drop] = test.pairOf(motion, 0)
                check(fade?.duration === 200 && drop?.to === 0 && test.sameCurve(fade.easing.bezierCurve, Theme.easing.linear), "a plain 200 ms fade")
                test.mark()
                // The pointer is on the pill as it comes.
                pill.forceState = "hover"
                motion.sentPill(test.other, pill)
            } },
            { what: "a Sent pill that came in", until: () => test.landedSince().length > 0, then: () => {
                check(pill.message === "Sent “Q4 offsite”" && pill.visible, "Sent for the other send")
            } },
            { what: "a hover holds the Sent pill", timeout: 4000, until: () => driver.waited >= 2800, then: () => {
                check(pill.visible && !motion.busy, "it stays while the pointer is on it")
                pill.forceState = ""
            } },
            { what: "it leaves once the pointer goes", timeout: 4000, until: () => !pill.visible, then: () => {
                test.mark()
                motion.jump(test.send, pill, "failed")
                check(pill.visible && pill.error && pill.edge === "failed" && !motion.busy, "jump: the failed pill at once")
                check(test.spoken - test.spoken0 === 1, "heard once")
                motion.jump(test.send, pill, "failed")
                check(test.spoken - test.spoken0 === 1, "the same words are not heard again")
                motion.jump(test.send, pill, "sending")
                check(pill.message === "Sending “Car for Friday”" && pill.edge === "sending" && !pill.error, "jump: sending at once")
            } },
            { what: "jump lands nothing", until: () => driver.waited >= 100, then: () => {
                check(test.landedSince().length === 0, "no landing: " + test.landedSince())
                test.mark()
                motion.retext(test.send, pill, "queued")
            } },
            { what: "finish() mid-motion: the end at once", layout: false, until: () => pill.message.startsWith("Queued"), then: () => {
                check(test.shellOf(motion).visible, "the shell runs")
                motion.finish()
                check(JSON.stringify(test.landedSince()) === '["1 retext"]', "it lands at once: " + test.landedSince())
                check(!motion.busy && pill.surfaceShown && !test.shellOf(motion).visible && pill.edge === "queued", "the end state")
                check(test.moving(motion).length === 0, "nothing runs: " + test.moving(motion))
                test.mark()
                motion.retext(test.send, pill, "sending")
            } },
            { what: "another toast takes the slot mid-motion", layout: false, until: () => pill.message.startsWith("Sending"), then: () => {
                flow.toastOutbox = -1
                pill.sendRecord = false
                pill.retext("Archived “Lease renewal”", "check", "Undo", "", "Z")
                check(JSON.stringify(test.landedSince()) === '["1 retext"]', "the step lands: " + test.landedSince())
                check(!motion.busy && pill.surfaceShown && !test.shellOf(motion).visible, "the toast is its own again")
                pill.close()
            } },
            { what: "reduced motion: a 200 ms cross-fade", until: () => !pill.visible, then: () => {
                Theme.motionScale = 0
                motion.jump(test.send, pill, "sending")
                test.mark()
                test.timing = [{ name: "fade", ms: 200, running: () => motion.busy }]
                motion.retext(test.send, pill, "queued")
            } },
            { what: "the old words fade over the new ones", layout: false, until: () => pill.message.startsWith("Queued"), then: () => {
                check(!test.shellOf(motion).visible && pill.surfaceShown, "no shell: the pill's surface takes its new width at once")
            } },
            { what: "the fade lands", until: () => test.landedSince().length > 0 && test.timed("fade"), then: () => {
                check(test.onTime("fade"), `200 ms: ${test.early.fade} ${test.late.fade}`)
                check(pill.edge === "queued" && test.spoken - test.spoken0 === 1, "the light, and one sentence heard")
                Theme.motionScale = 1
                motion.jump(test.send, pill, "removed")
                check(!pill.visible, "jump to removed closes the pill")
                motion.jump(test.send, pill, "sending")
            } },
            // A Sent that lands late (the GUI thread stalls while its shell runs) still shows its
            // time after it lands.
            { what: "Sending, for a late Sent", until: () => pill.opened && !motion.busy, then: () => {
                test.mark()
                motion.sentPill(test.send, pill)
            } },
            { what: "a long stall while Sent comes", layout: false, until: () => pill.message.startsWith("Sent"), then: () => {
                const end = Date.now() + 1500
                while (Date.now() < end) {}
            } },
            { what: "it lands late", until: () => test.landedSince().length > 0, then: () => test.lateAt = Date.now() },
            { what: "it stays its time after the landing", timeout: 4000, until: () => !pill.visible, then: () => {
                const shown = Date.now() - test.lateAt, owed = motion.sentLife - Theme.spring.quick.duration
                check(shown >= 0.9 * owed, `the Sent pill shows its time after a late landing: ${shown} ms of ${owed}`)
                win.visible = true
            } },
            { what: "the compose window shows", until: () => win.visible && win.width === 520, then: () => {
                test.mark()
                winMotion.enter(test.windowSend, winPill)
            } },
            { what: "a compose window's pill comes in", until: () => test.landedSince().length > 0, then: () => {
                check(JSON.stringify(test.landedSince()) === '["3 enter"]' && winPill.visible, "in the window's own pill")
                test.mark()
                winMotion.failPill(test.windowSend, winPill)
            } },
            { what: "a window keeps its error pill", until: () => test.landedSince().length > 0, then: () => {
                check(winPill.error && winPill.action === "Edit" && winPill.sendRecord && !winPill.timed && !winPill.escDismisses,
                      "Edit, with no lifetime")
                check(winPill.edge === "failed", "the failed rim")
                test.mark()
                test.timing = [{ name: "window", ms: 1200, running: () => flow.finishedSlots.length === 0 }]
                winMotion.sentPill(test.windowSend, winPill)
            } },
            { what: "Sent in a window ends its send after 1.2 s", until: () => flow.finishedSlots.length === 1 && test.timed("window"), then: () => {
                check(test.onTime("window"), `1.2 s: ${test.early.window} ${test.late.window}`)
                check(flow.finishedSlots[0] === win && JSON.stringify(test.landedSince()) === '["3 sentPill"]', "finishSent of this window, one landing")
                winPill.close()
            } },
            { what: "the window pill closed", until: () => !winPill.visible, then: () => {
                test.mark()
                // A slow entrance (2 s), so a landing at the resize is not its end.
                Theme.motionScale = 4
                winMotion.enter(test.windowSend, winPill)
            } },
            { what: "a resize ends the window part's step", layout: false, until: () => winPill.visible && winMotion.busy, then: () => {
                test.resizedAt = Date.now()
                win.width = 560
            } },
            { what: "it lands at the resize", until: () => test.landedSince().length > 0, then: () => {
                check(Date.now() - test.resizedAt < 1000, "at the resize, not at the entrance's end: " + (Date.now() - test.resizedAt) + " ms")
                check(JSON.stringify(test.landedSince()) === '["3 enter"]', "one landing: " + test.landedSince())
                check(!winMotion.busy && winPill.contentItem.opacity === 1 && winPill.contentItem.y === 0, "at rest")
                Theme.motionScale = 1
                winPill.close()
            } },
            { what: "nothing runs at the end", until: () => !winPill.visible && !pill.visible, then: () => {
                check(test.moving(motion).length === 0 && test.moving(winMotion).length === 0, "no motion left")
                win.visible = false
            } },
        ]
    }
}
