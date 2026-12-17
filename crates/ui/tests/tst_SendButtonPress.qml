// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtQuick
import QtTest
import Hyperbox.Ui
import "support"

// Run by crates/app/tests/qml.rs. The Send press (SendButton `press`, `pulse`): a click on Send
// gives the button (0.95 in 70 ms, back on the bouncy spring at 90 ms) while its plane hops up and
// to the right and comes back, all on animators; Ctrl Enter in the box plays the same, and only for
// a send that goes; a press that plays is not started again; none at reduced motion. Each click
// sends once, as before. `submitting` shows a spinner in the plane's place after 400 ms (a still
// clock at reduced motion). At rest Send draws as the kit's Button with its send icon, within 2/255.
Item {
    id: test
    width: 900
    height: 700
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
    function named(name) { return find(reply.sendButton, i => i.objectName === name) }
    function click(item) {
        events.mouseClick(item, item.width / 2, item.height / 2, Qt.LeftButton, Qt.NoModifier, -1)
    }
    function key(k, modifiers) {
        events.keyClick(k, modifiers ?? Qt.NoModifier, -1)
    }
    function animators(group) {
        const found = []
        const open = a => {
            if (a instanceof ParallelAnimation || a instanceof SequentialAnimation)
                for (let i = 0; i < a.animations.length; i++) open(a.animations[i])
            else found.push(a)
        }
        open(group)
        return found
    }
    // The press: the running animation in the SendButton's own data.
    function pressMotion() {
        const data = reply.sendButton.data
        for (let i = 0; i < data.length; i++)
            if (data[i] instanceof ParallelAnimation) return data[i]
        return null
    }
    function sameCurve(a, b) {
        return a.length === b.length && a.every((v, i) => Math.abs(v - b[i]) < 1e-9)
    }
    TestEvent { id: events }
    TestResult { id: result }
    // TestResult.grabImage takes an item's place in its parent as its place in the window.
    Item { id: probeA }
    Item { id: probeB }
    // Two grabs of one size whose pixels differ by 2/255 at most (the icon's edges are drawn
    // where the item sits in the window, to the fraction of a pixel).
    function alike(a, b) {
        if (a.width !== b.width || a.height !== b.height || a.width === 0) return false
        for (let y = 0; y < a.height; ++y) {
            for (let x = 0; x < a.width; ++x) {
                const p = a.pixel(x, y), q = b.pixel(x, y)
                if (Math.abs(p.r - q.r) > 2 / 255 || Math.abs(p.g - q.g) > 2 / 255 || Math.abs(p.b - q.b) > 2 / 255
                        || Math.abs(p.a - q.a) > 2 / 255)
                    return false
            }
        }
        return true
    }
    function grab(probe, item) {
        const p = item.parent.mapToItem(test, item.x, item.y)
        probe.x = p.x
        probe.y = p.y
        probe.width = item.width
        probe.height = item.height
        return result.grabImage(probe)
    }

    property var log: []
    InlineReply {
        id: reply
        x: 20
        y: 300
        width: 640
        to: ["Lina Haddad"]
        recipients: [{ name: "Lina Haddad", email: "lina@example.com", field: "to" }]
        onSendClicked: test.log.push("send")
    }
    // The kit's Send as every other button draws it, on the same card.
    Rectangle {
        x: 20
        y: 40
        width: 200
        height: 60
        color: Theme.surfaceCard
        Button {
            id: reference
            x: 20
            y: 12
            variant: "primary"
            join: "start"
            icon.name: "send"
            text: qsTr("Send")
        }
    }

    property real waitStarted: 0
    StepDriver {
        id: driver
        timeout: 3000
        steps: [
            { what: "Send at rest draws as the kit's Button", then: () => {
                  Theme.motionScale = 1
                  const send = reply.sendButton.sendButton
                  check(send.width === reference.width && send.height === reference.height,
                        "the same size: " + send.width + "x" + send.height + " and " + reference.width + "x" + reference.height)
                  check(test.alike(test.grab(probeA, send), test.grab(probeB, reference)), "the same pixels, within 2/255")
                  test.click(send)
              } },
            { what: "a click sends once and presses", layout: false, then: () => {
                  check(test.log.join() === "send", "one send, got " + test.log)
                  const motion = test.pressMotion()
                  check(motion && motion.running, "the press plays")
                  const parts = test.animators(motion)
                  check(parts.every(a => a instanceof ScaleAnimator || a instanceof XAnimator || a instanceof YAnimator
                                    || a instanceof OpacityAnimator), "on animators only")
                  const scale = parts.filter(a => a instanceof ScaleAnimator)
                  check(scale.length === 2 && scale[0].to === 0.95 && scale[0].duration === 70
                        && test.sameCurve(scale[0].easing.bezierCurve, [0, 0, 0.58, 1, 1, 1]),
                        "the button gives to 0.95 in 70 ms")
                  const comeBack = 20 + Theme.spring.bouncy.duration
                  check(scale[1].from === 0.95 && scale[1].to === 1 && scale[1].duration === comeBack
                        && test.sameCurve(scale[1].easing.bezierCurve, Motion.delayed(Theme.spring.bouncy.curve, 20, comeBack)),
                        "and comes back on the bouncy spring at 90 ms")
                  const plane = test.named("sendPlane")
                  const hop = parts.filter(a => a.target === plane)
                  const peak = Motion.reach([0, 0, 0.58, 1, 1, 1], 0.4) * 300, back = Motion.reach([0, 0, 0.58, 1, 1, 1], 0.41) * 300
                  check(hop.length === 6, "the plane hops: " + hop.length)
                  check(hop.some(a => a instanceof XAnimator && a.to === 6 && Math.abs(a.duration - peak) < 1)
                        && hop.some(a => a instanceof YAnimator && a.to === -6 && Math.abs(a.duration - peak) < 1)
                        && hop.some(a => a instanceof OpacityAnimator && a.to === 0 && Math.abs(a.duration - peak) < 1),
                        "up and to the right and out in " + peak.toFixed(1) + " ms")
                  check(hop.some(a => a instanceof XAnimator && a.to === 0 && Math.abs(a.duration - (back - peak)) < 1),
                        "back in place at " + back.toFixed(1) + " ms")
                  check(hop.some(a => a instanceof OpacityAnimator && a.to === 1 && Math.abs(a.duration - (300 - back)) < 1),
                        "and in again by 300 ms")
                  test.click(reply.sendButton.sendButton)
              } },
            { what: "a second click while it plays", layout: false, then: () => {
                  check(test.log.join() === "send,send", "each click sends once, got " + test.log)
              } },
            { what: "the press ends", until: () => !test.pressMotion().running, then: () => {
                  const send = reply.sendButton.sendButton, plane = test.named("sendPlane")
                  check(send.scale === 1 && plane.x === 0 && plane.y === 0 && plane.opacity === 1, "at rest")
                  reply.editor.forceActiveFocus()
                  test.key(Qt.Key_Return, Qt.ControlModifier)
              } },
            { what: "Ctrl Enter sends and pulses", layout: false, then: () => {
                  check(test.log.join() === "send,send,send", "one send, got " + test.log)
                  check(test.pressMotion().running, "the same press plays")
              } },
            { what: "the pulse ends", until: () => !test.pressMotion().running, then: () => {
                  reply.recipients = [{ name: "lina@", email: "lina@", field: "to", invalid: true }]
                  test.key(Qt.Key_Return, Qt.ControlModifier)
                  check(test.log.length === 3 && !test.pressMotion().running, "a send that does not go does not pulse")
                  reply.recipients = [{ name: "Lina Haddad", email: "lina@example.com", field: "to" }]
                  Theme.motionScale = 0
                  test.click(reply.sendButton.sendButton)
                  check(test.log.length === 4 && !test.pressMotion().running, "at reduced motion Send sends with no press")
                  Theme.motionScale = 1
                  reply.sendButton.submitting = true
                  test.waitStarted = Date.now()
              } },
            { what: "no spinner before 400 ms", layout: false, until: () => Date.now() - test.waitStarted >= 300, then: () => {
                  check(!test.named("sendWaiting").visible && test.named("sendPlane").visible, "the plane still shows at 300 ms")
              } },
            { what: "the spinner after 400 ms", layout: false, until: () => test.named("sendWaiting").visible, then: () => {
                  check(Date.now() - test.waitStarted >= 390, "after 400 ms: " + (Date.now() - test.waitStarted))
                  check(!test.named("sendPlane").visible, "in the plane's place")
                  Theme.motionScale = 0
              } },
            { what: "a still clock at reduced motion", then: () => {
                  check(test.named("sendWaitingStill").visible, "the still clock")
                  Theme.motionScale = 1
                  reply.sendButton.submitting = false
              } },
            { what: "the plane is back", then: () => {
                  check(test.named("sendPlane").visible && !test.named("sendWaiting").visible && !test.named("sendWaitingStill").visible,
                        "the plane, no spinner")
              } },
        ]
    }
}
