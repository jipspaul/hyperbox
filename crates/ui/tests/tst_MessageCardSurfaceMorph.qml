// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtQuick
import QtQuick.Layouts
import QtTest
import Hyperbox.Ui
import "support"

// The reply box goes into the send pill and comes back (Undo): the card's layout is final in the
// first frame, its focus ring goes at once, and only its surface moves, on the smooth spring,
// behind content already at its end, so the reader moves only through its glide. Below other
// content (a reply in the middle of a thread) the card's height closes on the smooth spring
// instead. A window that resizes across width-medium and down to a phone's width during a fold
// and an unfold, with the card's light on, ends both in place (the crash of a ShaderEffectSource
// in a resize, tst_PreviewResize). Reduced motion has no motion.
Item {
    id: test
    readonly property bool busy: driver.busy
    property real withBox: 0
    property real folded: 0
    // Widths that cross width-medium both ways and reach a phone's width.
    readonly property var widths: [880, 900, 600, 380, 1000, 420, 892, 891, 1440, 380, 1280]
    function resizes(what) {
        return widths.map(w => ({ what: what + ": the window is " + w + " px wide", then: () => test.Window.window.width = w }))
    }

    Rectangle { anchors.fill: parent; color: Theme.canvas }
    MessageCard {
        id: card
        x: 40
        y: 40
        width: Math.min(560, test.width - 80)
        height: implicitHeight
        from: "Lina Haddad"
        email: "to you, Omar, Sara"
        time: "08:31"
        bodyComponent: Component {
            Label {
                text: "OK, let us decide by Wednesday. Thursday or Friday?"
                style: Theme.text.body
                color: Theme.fg
            }
        }
    }
    // The reply box: a stand-in of the composer's height.
    Rectangle {
        id: box
        Layout.fillWidth: true
        implicitHeight: 140
        color: "transparent"
    }
    Rectangle { id: early; width: 1; height: 1 }
    Rectangle { id: late; width: 1; height: 1 }
    OpacityAnimator { id: earlyEnd; target: early; from: 1; to: 0.5 }
    OpacityAnimator { id: lateEnd; target: late; from: 1; to: 0.5 }
    NumberAnimation { id: earlyGui; target: early; property: "x"; from: 0; to: 1 }
    NumberAnimation { id: lateGui; target: late; property: "x"; from: 0; to: 1 }
    TestResult { id: result }

    function partOf(item, type) {
        for (let i = 0; i < item.children.length; i++)
            if (item.children[i] instanceof type) return item.children[i]
        return null
    }
    readonly property Item surface: partOf(card.background, Surface)
    // The accent ring of a focused box (a FocusRing is a Rings too).
    readonly property Item ring: {
        for (let i = 0; i < card.background.children.length; i++) {
            const part = card.background.children[i]
            if (part instanceof Rings && !(part instanceof FocusRing)) return part
        }
        return null
    }
    readonly property var shell: partOf(card.background, Loader)?.item ?? null
    function check(ok, what) {
        if (!ok) driver.fail(what)
    }
    function references(ms, animator) {
        const [a, b] = animator ? [earlyEnd, lateEnd] : [earlyGui, lateGui]
        a.duration = 0.9 * ms
        b.duration = 1.1 * ms
        a.start()
        b.start()
    }
    function landedInTime(what, animator) {
        const [a, b] = animator ? [earlyEnd, lateEnd] : [earlyGui, lateGui]
        check(!a.running, what + " ended before 0.9 of the smooth spring's " + Theme.spring.smooth.duration + " ms")
        check(b.running, what + " ended after 1.1 of the smooth spring's " + Theme.spring.smooth.duration + " ms")
    }

    StepDriver {
        id: driver
        steps: [
            { what: "the box opens in the card",
              then: () => {
                  Theme.motionScale = 1
                  card.reply = box
                  card.replying = true
              } },
            { what: "the box is in", until: () => card.height === card.finalHeight && card.replyOpacity === 1,
              then: () => card.replyFocus = true },
            { what: "the focus in the box rings the card", until: () => test.ring.visible,
              then: () => {
                  test.withBox = card.height
                  // The go step of a fold: the box leaves for the pill, then the card folds.
                  card.reply = null
                  card.replying = false
                  card.replyFocus = false
                  card.foldReply()
                  test.references(Theme.spring.smooth.duration, true)
                  test.folded = card.finalHeight
                  test.check(test.folded < test.withBox - 100, "the slot closes: " + test.withBox + " to " + test.folded)
                  test.check(card.implicitHeight === test.folded && card.height === test.folded, "the layout is final at once, got " + card.implicitHeight)
                  test.check(card.replySpace === 0 && card.replyOpacity === 0, "the slot is gone at once")
                  test.check(!test.ring.visible, "the focus ring goes at once with the box")
                  test.check(card.surfaceMoving && !test.surface.visible, "the surface moves on its own, over the card's Surface")
                  test.check(test.shell && test.shell.from.height === test.withBox && test.shell.to.height === test.folded,
                             "the surface closes from " + test.withBox + " to " + test.folded + ", got " + test.shell?.from + " to " + test.shell?.to)
                  // Its first frame: the card's look down to where the box ended, behind content at its end.
                  const img = result.grabImage(test)
                  const fill = Theme.surfaceCard
                  let off = 0
                  for (let y = card.y + test.folded + 4; y < card.y + test.withBox - 4; y += 3)
                      for (let x = card.x + 20; x < card.x + card.width - 20; x += 7)
                          off = Math.max(off, Math.abs(img.red(x, y) - Math.round(fill.r * 255)), Math.abs(img.green(x, y) - Math.round(fill.g * 255)),
                                         Math.abs(img.blue(x, y) - Math.round(fill.b * 255)))
                  test.check(off <= 2, "the surface covers the closing slot in its first frame, off by " + off)
              } },
            { what: "the surface lands on the smooth spring", layout: false, until: () => !card.surfaceMoving,
              then: () => {
                  test.landedInTime("the fold", true)
                  test.check(test.surface.visible && test.shell === null, "the card's Surface takes over")
                  test.check(card.height === test.folded, "the card keeps its folded height")
              } },
            { what: "references end", layout: false, until: () => !lateEnd.running,
              then: () => {
                  // Undo: the box is back, hidden by the stage until it lands.
                  card.reply = box
                  card.unfoldReply(test.folded)
                  test.references(Theme.spring.smooth.duration, true)
                  test.check(card.implicitHeight === test.withBox && card.replyOpacity === 1, "the layout is final at once, got " + card.implicitHeight)
                  test.check(card.surfaceMoving && test.shell.from.height === test.folded && test.shell.to.height === test.withBox,
                             "the surface grows from " + test.folded + " to " + test.withBox)
              } },
            { what: "the surface lands again", layout: false, until: () => !card.surfaceMoving,
              then: () => {
                  test.landedInTime("the unfold", true)
                  card.replyFocus = true
              } },
            { what: "the focus ring comes back with the focus", until: () => test.ring.visible && test.ring.opacity === 1 },
            { what: "references end again", layout: false, until: () => !lateEnd.running,
              then: () => {
                  // A reply in the middle of a thread: the height closes, and what is below moves up with it.
                  card.reply = null
                  card.replyFocus = false
                  card.foldReply(true)
                  test.references(Theme.spring.smooth.duration, false)
                  test.check(!card.surfaceMoving, "the card's own surface follows its height")
                  test.check(card.implicitHeight > test.folded + 100, "the height closes over time, not at once")
                  test.check(!test.ring.visible, "the focus ring goes at once")
              } },
            { what: "the height closes on the smooth spring", layout: false, until: () => card.replySpace === 0,
              then: () => {
                  test.landedInTime("the closing height", false)
                  test.check(card.implicitHeight === test.folded, "the card ends folded")
              } },
            { what: "references end once more", layout: false, until: () => !lateGui.running,
              then: () => {
                  card.reply = box
                  card.unfoldReply(test.folded, true)
                  test.check(!card.surfaceMoving && card.implicitHeight < test.withBox - 100, "the height opens over time")
              } },
            { what: "the height opens to the box", layout: false, until: () => card.replySpace === card.replyTarget,
              then: () => {
                  card.edge = "sending"
                  card.reply = null
                  card.foldReply()
              } },
            ...test.resizes("a fold"),
            { what: "the fold ends in place", until: () => !card.surfaceMoving,
              then: () => {
                  test.check(test.surface.visible && test.shell === null && card.height === card.finalHeight
                             && card.replySpace === 0, "the card ends folded, on its own Surface")
                  card.reply = box
                  card.unfoldReply(card.height)
              } },
            ...test.resizes("an unfold"),
            { what: "the unfold ends in place", until: () => !card.surfaceMoving,
              then: () => {
                  test.check(test.surface.visible && test.shell === null && card.height === card.finalHeight
                             && card.replySpace === card.replyTarget, "the card ends with its box, on its own Surface")
                  card.edge = ""
              } },
            { what: "reduced motion", then: () => {
                  // Reduced motion: no motion at all; the stage crossfades the box.
                  Theme.motionScale = 0
                  card.reply = null
                  card.foldReply()
                  test.check(!card.surfaceMoving && card.implicitHeight === test.folded, "reduced motion folds at once")
                  card.reply = box
                  card.unfoldReply(test.folded)
                  test.check(!card.surfaceMoving && card.implicitHeight === test.withBox, "reduced motion unfolds at once")
              } },
        ]
    }
}
