// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtQuick
import QtTest
import Hyperbox.Ui
import "support"

// Run by crates/app/tests/qml.rs. A list row while your reply leaves (ThreadRow `status`): the
// countdown's clock and seconds, the clock alone when the time is up, Sending (a spinner, or a still
// glyph when its light is capped), Queued and Not sent. Screen readers hear one fixed word for each
// status, never the seconds. With `statusMotion`, a change from or to a send status fades the old
// status out over 120 ms, then the new one in over 200 ms; a change between other statuses and a
// row without it change at once. `slideFrom(dy)` slides the row's parts from their old place on the
// smooth spring, raises a row that moves up, and `stopSlide()` puts everything at rest at once.
Item {
    id: test
    width: 600
    height: 300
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
    function named(name) { return find(row, i => i.objectName === name && i.visible) }
    function spinner() { return find(row, i => i instanceof Spinner && i.visible) }
    // The status that the slot draws.
    function drawn() {
        return named("countdownStatus") ? "countdown" : named("queuedStatus") ? "queued" : named("notSentStatus") ? "notSent"
            : named("stillSendingStatus") ? "stillSending" : spinner() ? "sending"
            : find(row, i => i.text === "Draft" && i.visible) ? "draft" : named("noReplyStatus") ? "noReply" : ""
    }
    // The row's motions (made the first time it moves): every animator, or the running ones.
    function animators(item, all) {
        const found = []
        const open = a => {
            if (a instanceof ParallelAnimation || a instanceof SequentialAnimation)
                for (let i = 0; i < a.animations.length; i++) open(a.animations[i])
            else found.push(a)
        }
        const parts = item.motion
        if (parts)
            for (let i = 0; i < parts.data.length; i++)
                if (parts.data[i] instanceof Animation && (all || parts.data[i].running)) open(parts.data[i])
        return found
    }
    function runningAnimators(item) { return animators(item, false) }

    ThreadRow {
        id: row
        x: 0
        y: 40
        width: 560
        from: "Lina Haddad"
        subject: "Q4 offsite: which day?"
        snippet: "OK, let’s decide by Wednesday"
        time: "08:31"
        account: 7
        accountStyle: "bar"
    }

    // References, started with a status change: 0.9 and 1.1 of the fade out (120 ms), on the
    // render thread as the fade is.
    property bool earlyDone: false
    property bool lateDone: false
    property var swapped: null
    Rectangle { id: early; width: 1; height: 1
        OpacityAnimator { id: earlyRef; target: early; from: 1; to: 0; duration: 0.9 * 120; onFinished: test.earlyDone = true } }
    Rectangle { id: late; width: 1; height: 1; x: 2
        OpacityAnimator { id: lateRef; target: late; from: 1; to: 0; duration: 1.1 * 120 + 200; onFinished: test.lateDone = true } }
    Connections {
        target: row
        function onShownStatusChanged() {
            if (test.swapped === null) test.swapped = { early: test.earlyDone, late: test.lateDone, to: row.shownStatus }
        }
    }

    StepDriver {
        id: driver
        timeout: 3000
        steps: [
            { what: "the countdown", then: () => {
                  Theme.motionScale = 1
                  check(row.motion === null, "a row makes no motions before it moves")
                  row.status = "countdown"
                  row.seconds = 5
              } },
            { what: "a clock and its seconds, named without them", then: () => {
                  check(test.drawn() === "countdown", "the countdown shows, got " + test.drawn())
                  const seconds = test.named("countdownSeconds")
                  check(seconds && seconds.text === "5s", "the seconds: " + seconds?.text)
                  check(row.Accessible.name === "Lina Haddad, Q4 offsite: which day?. Sending soon", "named: " + row.Accessible.name)
                  row.seconds = 4
                  check(row.Accessible.name === "Lina Haddad, Q4 offsite: which day?. Sending soon", "the name never holds the seconds")
              } },
            { what: "the next second", then: () => {
                  check(test.named("countdownSeconds").text === "4s", "4s")
                  row.seconds = -1
              } },
            { what: "the time is up: the clock alone", then: () => {
                  check(test.drawn() === "countdown" && test.named("countdownSeconds") === null, "no seconds once the time is up")
                  row.status = "sending"
              } },
            { what: "Sending: the spinner", then: () => {
                  check(test.drawn() === "sending", "a spinner, got " + test.drawn())
                  check(row.Accessible.name.endsWith(". Sending"), "named Sending")
                  row.live = false
              } },
            { what: "a capped light: a still send glyph", then: () => {
                  check(test.drawn() === "stillSending" && test.spinner() === null, "a still glyph, got " + test.drawn())
                  row.live = true
                  row.status = "queued"
              } },
            { what: "Queued", then: () => {
                  check(test.drawn() === "queued", "a clock, got " + test.drawn())
                  check(row.Accessible.name.endsWith(". Queued"), "named Queued")
                  row.status = "notSent"
              } },
            { what: "Not sent", then: () => {
                  check(test.drawn() === "notSent", "an alert, got " + test.drawn())
                  check(Qt.colorEqual(test.named("notSentStatus").color, Theme.danger), "in danger")
                  check(row.Accessible.name.endsWith(". Not sent"), "named Not sent")
                  check(!row.dimmed, "a row with a send status is not dimmed")
                  row.status = "draft"
                  check(test.drawn() === "draft", "without statusMotion a change is at once")
                  row.status = "countdown"
                  row.seconds = 3
                  row.statusMotion = true
              } },
            { what: "Undo: the clock fades out, then Draft fades in", then: () => {
                  test.swapped = null
                  test.earlyDone = false
                  test.lateDone = false
                  // Started around the change in this order: a frame that ends all three (a busy
                  // machine) ends them in the order they started.
                  earlyRef.restart()
                  row.status = "draft"
                  lateRef.restart()
                  check(test.drawn() === "countdown", "the clock stays while it fades")
                  const out = test.runningAnimators(row).filter(a => a instanceof OpacityAnimator)
                  check(out.length === 1 && out[0].duration === 120 && out[0].to === 0, "the clock fades out over 120 ms")
                  const fadeIn = test.animators(row, true).filter(a => a instanceof OpacityAnimator && a.to === 1)
                  check(fadeIn.length === 1 && fadeIn[0].duration === 200 && !fadeIn[0].running, "then Draft fades in over 200 ms")
              } },
            { what: "Draft comes after the fade out", layout: false, until: () => test.swapped !== null,
              then: () => check(test.swapped.to === "draft" && test.swapped.early && !test.swapped.late,
                                "the swap comes after 0.9 of the fade out: " + JSON.stringify(test.swapped)) },
            { what: "the fade in ends", until: () => test.runningAnimators(row).length === 0, then: () => {
                  check(test.drawn() === "draft", "Draft shows")
                  row.status = "sending"
                  row.status = "queued"
              } },
            { what: "a change during a crossfade goes on from where that one went", layout: false, then: () => {
                  check(row.shownStatus === "sending" && test.drawn() === "sending", "the first change shows at once: " + test.drawn())
                  const out = test.runningAnimators(row).filter(a => a instanceof OpacityAnimator)
                  check(out.length === 1 && out[0].to === 0, "and fades out for the second")
              } },
            { what: "the second change lands", until: () => test.runningAnimators(row).length === 0, then: () => {
                  check(test.drawn() === "queued", "Queued shows: " + test.drawn())
                  row.status = "draft"
                  check(row.motion !== null, "the row made its motions when it first needed them")
                  row.status = "noReply"
                  check(test.drawn() === "noReply", "a change between other statuses is at once")
                  row.status = "sending"
                  row.stopSlide()
                  check(test.drawn() === "sending" && test.runningAnimators(row).length === 0,
                        "stopSlide puts the status at rest at once")
                  row.slideFrom(120)
              } },
            { what: "a row that moves up slides from below, raised", layout: false, then: () => {
                  const moving = test.runningAnimators(row).filter(a => a instanceof YAnimator)
                  check(moving.length === 3, "the fill, the content and the account bar slide: " + moving.length)
                  check(moving.every(a => a.from - a.to === 120 && a.duration === Theme.spring.smooth.duration
                                    && a.easing.bezierCurve.length === Theme.spring.smooth.curve.length),
                        "120 px on the smooth spring")
                  check(moving.some(a => a.target === row.background) && moving.some(a => a.target === row.contentItem),
                        "on the fill and the content")
                  check(row.raised && row.z === 2, "raised over the rows it passes")
                  check(test.find(row.background, i => i instanceof BoxShadow) !== null, "with its shadow")
                  row.stopSlide()
                  check(row.background.y === row.topInset && row.contentItem.y === row.topPadding, "at rest at once")
                  check(!row.raised && row.z === 0, "lowered")
                  const bar = test.named("rowAccountBar")
                  check(bar.y === 7 && bar.height === row.height - 14, "the account bar at its place")
                  row.slideFrom(-30)
              } },
            { what: "a row that moves down slides from above, not raised", layout: false, then: () => {
                  check(!row.raised && row.z === 0, "not raised")
                  check(test.runningAnimators(row).filter(a => a instanceof YAnimator).length === 3, "it slides")
              } },
            { what: "the slide ends at rest", until: () => test.runningAnimators(row).length === 0, then: () => {
                  check(row.background.y === row.topInset && row.contentItem.y === row.topPadding, "the parts at their places")
                  check(test.named("rowAccountBar").y === 7, "the account bar at its place")
                  Theme.motionScale = 0
                  row.slideFrom(80)
                  check(test.runningAnimators(row).length === 0 && !row.raised, "no slide at reduced motion")
                  Theme.motionScale = 1
              } },
        ]
    }
}
