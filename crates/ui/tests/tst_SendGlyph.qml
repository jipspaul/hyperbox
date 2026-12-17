// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtQuick
import QtTest
import Hyperbox.Ui
import "support"

// Run by crates/app/tests/qml.rs. SendGlyph, the send pill's plane and check: at rest the check is
// the Icon pixel for pixel (also with `drawn` at the check's length), and the plane is the Icon
// away from its corners; drawn part way it shows that part only, flipped it is the mirrored Icon,
// launched it is gone. Its motions run for their time on the render thread: each is timed against
// reference animators of 0.9 and 1.1 of it (40 ms off at least), started in the same step (the
// env line puts both threads on the wall clock). At motion scale 0 nothing moves.
Item {
    id: test
    width: 400
    height: 120
    readonly property bool busy: driver.busy

    function check(ok, what) {
        if (!ok) console.error("FAIL: " + what)
    }
    TestResult { id: result }

    Rectangle {
        anchors.fill: parent
        color: Theme.surfaceRaised
    }

    // The largest difference of one channel (0..255) between two items' pixels, around their 16 px
    // box, leaving out the pixels for which `skip(x, y)` (item px) is true. Items sit at whole px.
    function worst(a, b, skip) {
        const image = result.grabImage(test)
        const pa = at(a), pb = at(b)
        let most = 0
        for (let y = -3; y < 19; ++y) {
            for (let x = -3; x < 19; ++x) {
                if (skip && skip(x + 0.5, y + 0.5)) continue
                for (const channel of ["red", "green", "blue"])
                    most = Math.max(most, Math.abs(image[channel](pa.x + x, pa.y + y) - image[channel](pb.x + x, pb.y + y)))
            }
        }
        return most
    }
    // Where an item's box is, before its own transform.
    function at(a) { return a.parent.mapToItem(test, a.x, a.y) }
    // How many pixels of an item's box differ from the background.
    function inked(a) {
        const image = result.grabImage(test)
        const p = at(a)
        const bg = image.red(1, 1)
        let count = 0
        for (let y = -3; y < 19; ++y)
            for (let x = -3; x < 19; ++x)
                if (Math.abs(image.red(p.x + x, p.y + y) - bg) > 2) count++
        return count
    }
    function inkAt(a, x, y) {
        const image = result.grabImage(test)
        const p = at(a)
        return Math.abs(image.red(p.x + x, p.y + y) - image.red(1, 1))
    }
    // The plane's corners, on the 24 grid, and how far from each Qt's curve renderer draws it
    // otherwise (px): it ends its sharp round joins short, and blends its two subpaths over each
    // other where they meet, along the fold line from the nose.
    readonly property var corners: [[2, 9, 1.6], [15, 22, 1.6], [22, 2, 4], [11, 13, 1.6]]
    function nearCorner(x, y) {
        return corners.some(c => Math.hypot(x - c[0] * 16 / 24, y - c[1] * 16 / 24) < c[2])
    }
    // The ends of a check of `size` px: Qt ends a round cap a fraction of a pixel short, which
    // shows at sizes other than the pill's 16 px in one pixel or two.
    function nearEnds(size) {
        return (x, y) => [[20, 6], [4, 12]].some(c => Math.hypot(x - c[0] * size / 24, y - c[1] * size / 24) < 1.6)
    }

    Row {
        x: 10
        y: 10
        spacing: 9
        Icon { id: iconCheck; name: "check"; color: Theme.fgMuted }
        SendGlyph { id: plainCheck; name: "check"; color: Theme.fgMuted }
        Icon { id: iconSuccess; name: "check"; color: Theme.success }
        SendGlyph { id: success; name: "check"; color: Theme.success }
        Icon { id: iconSend; name: "send"; color: Theme.fgMuted }
        SendGlyph { id: send; name: "send"; color: Theme.fgMuted }
        Icon { id: iconThick; name: "check"; size: 13; stroke: 2; color: Theme.success }
        SendGlyph { id: thick; name: "check"; size: 13; stroke: 2; color: Theme.success }
    }
    Row {
        x: 10
        y: 50
        spacing: 9
        // The Undo's mirror, as the design draws it: scaleX(-1) translateX(2px) about the center.
        Icon {
            id: mirrored
            name: "send"
            transform: [Translate { x: 2 }, Scale { origin.x: 8; xScale: -1 }]
        }
        SendGlyph { id: flipped; name: "send"; flip: -1 }
        SendGlyph { id: drawing; name: "check"; color: Theme.success }
        SendGlyph { id: turning; name: "send" }
        SendGlyph { id: leaving; name: "send" }
        SendGlyph { id: popping; name: "check"; color: Theme.success }
        SendGlyph { id: still; name: "check" }
    }

    // References for the timing, 0.9 and 1.1 of each motion, and 40 ms off at least (a frame of a
    // busy machine can take 30 ms): they stand still, so only their running time counts. Each
    // notes, as it ends, whether the motion still ran.
    Item { id: anchor }
    property var early: ({})
    property var late: ({})
    function reference(name, ms, glyph) {
        const margin = Math.max(0.1 * ms, 40)
        const make = duration => Qt.createQmlObject(`import QtQuick; OpacityAnimator { from: 1; to: 1; duration: ${Math.round(duration)} }`, test)
        const first = make(ms - margin), last = make(ms + margin)
        for (const [ref, notes] of [[first, test.early], [last, test.late]]) {
            ref.target = anchor
            ref.finished.connect(() => notes[name] = glyph.moving)
            ref.start()
        }
    }

    StepDriver {
        id: driver
        steps: [
            { what: "at rest the check is the Icon, and the plane away from its corners",
              then: () => {
                  check(test.worst(iconCheck, plainCheck) <= 2, "the check equals Icon check within 2/255, off by " + test.worst(iconCheck, plainCheck))
                  check(test.worst(iconSuccess, success) <= 2, "in success too, off by " + test.worst(iconSuccess, success))
                  const ends = test.worst(iconThick, thick, test.nearEnds(13))
                  check(ends <= 2, "at 13 px with a 2 px stroke, away from its ends too, off by " + ends)
                  check(test.worst(iconThick, thick) <= 16, "and at its ends by a fringe only, off by " + test.worst(iconThick, thick))
                  const away = test.worst(iconSend, send, test.nearCorner)
                  check(away <= 2, "the plane equals Icon send away from its corners, off by " + away)
                  check(test.worst(iconSend, send) <= 24, "and its corners only in their edge, off by " + test.worst(iconSend, send))
                  plainCheck.drawn = Math.hypot(11, 11) + Math.hypot(5, 5)
              } },
            { what: "drawn at the check's length, it is the whole check",
              then: () => {
                                    check(test.worst(iconCheck, plainCheck) <= 2, "the check at drawn = its length equals Icon check, off by " + test.worst(iconCheck, plainCheck))
                  plainCheck.drawn = Math.hypot(11, 11)
              } },
            { what: "drawn to its first stroke, the second does not show",
              then: () => {
                  // The middle of the first stroke (14.5, 11.5) and of the second (6.5, 14.5), on the 24 grid.
                  check(test.inkAt(plainCheck, 9, 7) > 100, "the first stroke shows")
                  check(test.inkAt(plainCheck, 4, 9) === 0, "the second stroke does not show")
                  plainCheck.drawn = 0
              } },
            { what: "drawn to 0, nothing shows",
              then: () => {
                  check(test.inked(plainCheck) === 0, "nothing shows at drawn 0, " + test.inked(plainCheck) + " pixels")
                  plainCheck.rest()
              } },
            { what: "flipped, the plane is the mirrored Icon",
              then: () => {
                  check(plainCheck.drawn > 100 && plainCheck.flip === 1, "rest() shows it whole, pointing forward")
                  check(test.worst(iconCheck, plainCheck) <= 2, "and as the Icon again")
                  const off = test.worst(mirrored, flipped, (x, y) => test.nearCorner(14 - x, y))
                  check(off <= 2, "flip -1 is the design's mirror, scaleX(-1) translateX(2px), away from the corners, off by " + off)
                  Theme.motionScale = 1
                  drawing.draw(0)
                  test.reference("draw", 240, drawing)
                  turning.flipBack()
                  test.reference("flip", 220, turning)
                  leaving.launch()
                  test.reference("launch", 220, leaving)
                  popping.pop(100)
                  test.reference("pop", 100 + Theme.spring.bouncy.duration, popping)
              } },
            { what: "each motion ran for its time", layout: false, timeout: 3000,
              until: () => ["draw", "flip", "launch", "pop"].every(name => name in test.late),
              then: () => {
                  for (const [name, what] of [["draw", "the check draws in over 240 ms"], ["flip", "the plane turns over 220 ms"],
                                              ["launch", "the plane leaves over 220 ms"], ["pop", "the check pops in on bouncy after 100 ms"]])
                      check(test.early[name] === true && test.late[name] === false, what + ": running just before its end " + test.early[name] + ", just after it " + test.late[name])
                  check(drawing.drawn === 24, "drawn to the dash of 24, got " + drawing.drawn)
                  check(turning.flip === -1, "turned to -1, got " + turning.flip)
                  check(test.inked(leaving) === 0, "the launched plane is gone, " + test.inked(leaving) + " pixels")
                  leaving.rest()
                  Theme.motionScale = 0
              } },
            { what: "at rest again, after its motions",
              then: () => {
                  check(test.worst(iconSuccess, popping) <= 2, "the popped check is the Icon again, off by " + test.worst(iconSuccess, popping))
                  check(test.worst(iconSend, leaving, test.nearCorner) <= 2, "rest() brings the launched plane back")
                  // At motion scale 0 nothing moves.
                  still.draw(0)
                  check(!still.moving && still.drawn > 100, "draw shows the check whole at once")
                  still.flipBack()
                  check(!still.moving && still.flip === 1, "flipBack leaves it as it is")
                  still.pop(0)
                  check(!still.moving, "pop does not move")
                  still.launch()
                  check(!still.moving, "launch does not move")
              } },
            { what: "and it still shows", then: () => check(test.worst(iconCheck, still) <= 2, "the still check is the Icon") },
        ]
    }
}
