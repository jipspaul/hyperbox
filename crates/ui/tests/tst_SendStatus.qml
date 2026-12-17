// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtQuick
import QtTest
import Hyperbox.Ui
import "support"

// Run by crates/app/tests/qml.rs. The time slot of your own message on its way (MessageCard
// `sendStatus`, SendStatus): each status shows its words with its Accessible name, and a change is
// heard once (Not sent at once, never the time); a change moves the layout only through the slot's
// width, on the smooth spring after 60 ms, and every other part of it runs on animators; at rest
// the time is the card's own MailTimestamp, to the pixel; reduced motion crossfades in 200 ms with
// the width at once; the plane bobs only while it shows, with motion on and the light not capped
// (the card's `sendCapped`, or the cap of its edge light).
// The motions are timed against reference animators started in the same step: the offscreen
// window has no vsync, and the env line puts both threads on the wall clock.
Item {
    id: test
    width: 760
    height: 400
    readonly property bool busy: driver.busy

    function check(ok, what) {
        if (!ok) console.error("FAIL: " + what)
    }
    function find(item, pred) {
        if (!item) return null
        if (pred(item)) return item
        for (const child of item.children) {
            const found = find(child, pred)
            if (found) return found
        }
        return null
    }
    // Every animation that `item` and the items under it hold, groups opened up.
    function animations(item) {
        const found = []
        const open = a => {
            found.push(a)
            if (a instanceof ParallelAnimation || a instanceof SequentialAnimation)
                for (let i = 0; i < a.animations.length; i++) open(a.animations[i])
        }
        const walk = it => {
            for (let i = 0; i < it.data.length; i++) {
                const d = it.data[i]
                if (d instanceof Animation) open(d)
                else if (d instanceof Item) walk(d)
            }
        }
        walk(item)
        return found
    }
    function isAnimator(a) {
        return a instanceof OpacityAnimator || a instanceof XAnimator || a instanceof YAnimator
            || a instanceof ScaleAnimator || a instanceof RotationAnimator || a instanceof UniformAnimator
    }
    // The running top-level animations under `item`, and the leaves of each.
    function running(item) {
        const top = []
        const walk = it => {
            for (let i = 0; i < it.data.length; i++) {
                const d = it.data[i]
                if (d instanceof Animation && d.running) top.push(d)
                else if (d instanceof Item) walk(d)
            }
        }
        walk(item)
        return top
    }
    function leaves(a) {
        if (a instanceof ParallelAnimation || a instanceof SequentialAnimation) {
            let all = []
            for (let i = 0; i < a.animations.length; i++) all = all.concat(leaves(a.animations[i]))
            return all
        }
        return [a]
    }
    function allLeaves(list) { return list.reduce((all, a) => all.concat(leaves(a)), []) }
    function sameCurve(a, b) {
        return a.length === b.length && a.every((v, i) => Math.abs(v - b[i]) < 1e-9)
    }

    readonly property real sentAt: 1800000000
    readonly property Item status: card.sendStatusItem
    readonly property Item plainTime: find(plain, i => i instanceof MailTimestamp)
    property var heard: []

    MessageCard {
        id: card
        x: 20
        y: 20
        width: 680
        from: "You"
        email: "to Lina, Omar, Sara"
        canReplyAll: true
        sendTime: test.sentAt
    }
    // A card as the reader draws your own sent message: its time, the same instant.
    MessageCard {
        id: plain
        x: 20
        y: 200
        width: 680
        from: "You"
        email: "to Lina, Omar, Sara"
        canReplyAll: true
        time: Format.displayTime(test.sentAt)
        exactTime: Format.exactTime(test.sentAt)
    }

    // References, started in the step of a change: 0.9 and 1.1 of the width motion (60 ms plus the smooth spring).
    property bool earlyDone: false
    property bool lateDone: false
    property var widthLanded: null
    // GUI-thread references for the width, a GUI-thread motion.
    property real earlyValue: 0
    property real lateValue: 0
    NumberAnimation { id: earlyRef; target: test; property: "earlyValue"; from: 0; to: 1; duration: 0.9 * (60 + Theme.spring.smooth.duration); onFinished: test.earlyDone = true }
    NumberAnimation { id: lateRef; target: test; property: "lateValue"; from: 0; to: 1; duration: 1.1 * (60 + Theme.spring.smooth.duration); onFinished: test.lateDone = true }
    function widthMotion() {
        return running(test.status).find(a => a instanceof NumberAnimation && !isAnimator(a)) ?? null
    }
    // The face on show and the face that leaves, and their parts.
    function face(shown) {
        return test.status.children.filter(c => c.status !== undefined && c.status !== "").find(c => (c === test.status.shown) === shown) ?? null
    }
    function named(face, name) { return find(face, i => i instanceof Icon && i.name === name && i.visible) }

    // The card's edge light: it counts its laps while the window idles, and then rests capped
    // (`lapsRan`).
    function edgeLight() { return find(card, i => i instanceof SendEdge) }

    TestResult { id: result }
    // TestResult.grabImage takes an item's place in its parent as its place in the window: the
    // probes sit at the top over the parts they grab.
    Item { id: probeA }
    Item { id: probeB }
    // Where an item's box is, without its own transform (a Label moves its glyphs to the CSS baseline).
    function place(item, to) { return item.parent.mapToItem(to, item.x, item.y) }
    function grab(probe, item) {
        const p = place(item, test)
        probe.x = p.x
        probe.y = p.y
        probe.width = item.width
        probe.height = item.height
        return result.grabImage(probe)
    }

    StepDriver {
        id: driver
        timeout: 4000
        steps: [
            { what: "a card of your own message, sending", then: () => {
                  Theme.motionScale = 1
                  check(test.status === null && test.find(card, i => i instanceof SendStatus) === null,
                        "a card with no send status makes no SendStatus")
                  card.sendStatus = "sending"
                  test.status.announced.connect((text, assertive) => test.heard.push(text + (assertive ? "!" : "")))
              } },
            { what: "Sending shows and is heard once", until: () => test.status !== null && test.heard.length === 1,
              then: () => {
                  check(test.heard.join() === "Sending", "heard Sending, got " + test.heard)
                  check(test.status.Accessible.role === Accessible.StaticText && test.status.Accessible.name === "Sending",
                        "a status text named Sending, got " + test.status.Accessible.name)
                  const shown = test.face(true)
                  check(test.named(shown, "send") !== null, "the plane shows")
                  const bob = test.animations(shown).find(a => a.loops < 0)
                  check(bob && bob.running, "the plane bobs with motion on")
                  check(test.leaves(bob).every(test.isAnimator), "the bob runs on animators")
                  card.sendCapped = true
              } },
            { what: "a capped light holds the plane still", then: () => {
                  const bob = test.animations(test.face(true)).find(a => a.loops < 0)
                  check(!bob.running, "no bob while capped")
                  card.sendCapped = false
              } },
            { what: "the bob runs again", until: () => test.animations(test.face(true)).find(a => a.loops < 0).running,
              then: () => card.edge = "sending" },
            { what: "the edge's light reaches its cap (an idle window)", until: () => test.edgeLight() !== null, then: () => {
                  check(test.animations(test.face(true)).find(a => a.loops < 0).running, "the bob runs while the light does")
                  test.edgeLight().lapsRan = true
              } },
            { what: "the plane stops with the light", then: () => {
                  check(!test.animations(test.face(true)).find(a => a.loops < 0).running, "no bob once the light is capped")
                  test.edgeLight().lapsRan = false
                  card.edge = ""
              } },
            { what: "and runs again with it", until: () => test.animations(test.face(true)).find(a => a.loops < 0).running,
              then: () => card.visible = false },
            { what: "a hidden card holds the plane still", then: () => {
                  const bob = test.animations(test.face(true)).find(a => a.loops < 0)
                  check(!bob.running, "no bob in a hidden card")
                  card.visible = true
                  card.sendStatus = "retrying"
              } },
            { what: "Retrying: only the width moves the layout", layout: false, then: () => {
                  check(test.heard.join() === "Sending,Retrying", "heard Retrying once, got " + test.heard)
                  check(test.status.Accessible.name === "Retrying", "named Retrying")
                  const motions = test.running(test.status)
                  const layout = test.allLeaves(motions).filter(a => !test.isAnimator(a))
                  check(layout.length === 1 && layout[0].target === test.status && layout[0].property === "shownWidth",
                        "one motion moves the layout, the slot's width; got " + layout.map(a => a.property))
                  const width = layout[0]
                  check(width.duration === 60 + Theme.spring.smooth.duration && test.sameCurve(width.easing.bezierCurve, Motion.delayed(Theme.spring.smooth.curve, 60, 60 + Theme.spring.smooth.duration)),
                        "the width moves on the smooth spring after 60 ms; got " + width.duration)
              } },
            { what: "Retrying at rest", until: () => test.running(test.status).every(a => a.loops < 0),
              then: () => {
                  test.earlyDone = false
                  test.lateDone = false
                  test.widthLanded = null
                  // Started around the change in this order: a frame that ends all three (a busy
                  // machine) ends them in the order they started.
                  earlyRef.restart()
                  card.sendStatus = "sent"
                  lateRef.restart()
                  test.widthMotion().finished.connect(() => test.widthLanded = { early: test.earlyDone, late: test.lateDone })
              } },
            { what: "Sent: the plane leaves, the words rise after 140 ms and the check pops", layout: false, then: () => {
                  check(test.heard.join() === "Sending,Retrying,Sent", "heard Sent once, got " + test.heard)
                  const out = test.face(false), shown = test.face(true)
                  const leaving = test.running(out)
                  const fade = leaving.find(a => a instanceof OpacityAnimator && a.target === out)
                  check(fade && fade.duration === 120 && fade.to === 0, "the words before fade in 80 ms after 40 ms; got " + fade?.duration)
                  const plane = leaving.find(a => a instanceof ParallelAnimation)
                  const parts = plane ? test.leaves(plane) : []
                  check(parts.length === 4 && parts.every(a => a.duration === 220 && test.sameCurve(a.easing.bezierCurve, [0.3, 0, 0.8, 0.15, 1, 1])),
                        "the plane leaves in 220 ms on (0.3, 0, 0.8, 0.15)")
                  check(parts.some(a => a instanceof XAnimator && a.to === 12) && parts.some(a => a instanceof YAnimator && a.to === -9)
                        && parts.some(a => a instanceof RotationAnimator && a.to === -6), "up and to the right, turned 6 degrees")
                  const rising = test.running(shown)
                  const riseParts = rising.filter(a => a.target === shown || a.target === shown.children[0])
                  check(riseParts.length === 2 && riseParts.every(a => a.duration === 340 && test.sameCurve(a.easing.bezierCurve, Motion.delayed([0, 0, 0, 1, 1, 1], 140, 340))),
                        "the words rise and fade in over 200 ms after 140 ms")
                  check(riseParts.some(a => a instanceof YAnimator && a.from === 3 && a.to === 0)
                        && riseParts.some(a => a instanceof OpacityAnimator && a.from === 0 && a.to === 1), "they rise 3 px and fade in")
                  const pop = rising.find(a => a instanceof ScaleAnimator)
                  check(pop && pop.from === 0.6 && pop.to === 1 && pop.duration === 140 + 60 + Theme.spring.bouncy.duration
                        && test.sameCurve(pop.easing.bezierCurve, Motion.delayed(Theme.spring.bouncy.curve, 200, 200 + Theme.spring.bouncy.duration)),
                        "the check pops from 0.6 on the bouncy spring 60 ms after the words")
                  const draw = rising.find(a => a instanceof UniformAnimator)
                  check(draw && draw.uniform === "drawn" && draw.duration === 140 + 240
                        && test.sameCurve(draw.easing.bezierCurve, Motion.delayed([0, 0, 0, 1, 1, 1], 140, 380)),
                        "the check draws itself in over 240 ms with the words")
                  const glyph = test.find(shown, i => i instanceof SendGlyph && i.visible)
                  check(glyph && glyph.name === "check" && Qt.colorEqual(glyph.color, Theme.success), "the check shows, in success")
              } },
            { what: "the width lands between the references", timeout: 3000, until: () => test.widthLanded !== null && test.lateDone,
              then: () => {
                  check(test.widthLanded.early && !test.widthLanded.late,
                        "the width lands after 0.9 and before 1.1 of its motion: " + JSON.stringify(test.widthLanded))
                  check(test.status.width === test.face(true).implicitWidth, "the slot rests at the width of its words")
                  card.sendStatus = "time"
              } },
            { what: "the time: not heard", until: () => test.running(test.status).length === 0, then: () => {
                  check(test.heard.join() === "Sending,Retrying,Sent", "the time is not heard, got " + test.heard)
                  check(test.status.Accessible.ignored, "the slot leaves the time to its MailTimestamp")
                  const stamp = test.find(test.face(true), i => i instanceof MailTimestamp)
                  check(stamp.text === test.plainTime.text && stamp.exactTime === test.plainTime.exactTime && stamp.exactTime !== "",
                        "the time and its tooltip of the card's own: " + stamp.text + " / " + test.plainTime.text)
                  check(test.status.width === test.plainTime.width && test.status.height === test.plainTime.height,
                        "the slot is as large as the MailTimestamp: " + test.status.width + "x" + test.status.height
                        + " and " + test.plainTime.width + "x" + test.plainTime.height)
                  const a = test.place(test.status, card), b = test.place(test.plainTime, plain)
                  check(a.x === b.x && a.y === b.y, "in the same place on its card: " + a.x + "," + a.y + " and " + b.x + "," + b.y)
                  const mine = test.grab(probeA, test.status), theirs = test.grab(probeB, test.plainTime)
                  check(mine.width === theirs.width && mine.width > 0 && mine.equals(theirs),
                        "at rest the time slot draws as the MailTimestamp, to the pixel")
                  Theme.motionScale = 0
                  card.sendStatus = "failed"
              } },
            { what: "reduced motion: a 200 ms crossfade, the width at once", layout: false, then: () => {
                  check(test.heard.join() === "Sending,Retrying,Sent,Not sent!", "Not sent is heard at once, got " + test.heard)
                  check(test.status.Accessible.name === "Not sent" && !test.status.Accessible.ignored, "named Not sent")
                  check(test.status.implicitWidth === test.face(true).implicitWidth, "the width is at its end at once")
                  const all = test.allLeaves(test.running(test.status))
                  check(all.length === 2 && all.every(a => a instanceof OpacityAnimator && a.duration === 200),
                        "only the two 200 ms fades run: " + all.map(a => a + " " + a.duration))
                  check(all.some(a => a.to === 0) && all.some(a => a.to === 1), "the old words fade out as the new fade in")
                  check(test.named(test.face(true), "alert") !== null, "the alert shows")
              } },
            { what: "the crossfade ends", until: () => test.running(test.status).length === 0, then: () => {
                  card.sendStatus = "sending"
              } },
            { what: "no bob at reduced motion", then: () => {
                  const bob = test.animations(test.face(true)).find(a => a.loops < 0)
                  check(!bob.running, "the plane is still at reduced motion")
                  Theme.motionScale = 1
                  card.sendStatus = ""
              } },
            { what: "back to the time of every card", then: () => {
                  const own = test.status.parent.children.find(i => i instanceof MailTimestamp)
                  check(!test.status.visible && own.visible, "no status: the card's own time")
                  check(test.heard.join() === "Sending,Retrying,Sent,Not sent!,Sending", "each status was heard once, got " + test.heard)
              } },
        ]
    }
}
