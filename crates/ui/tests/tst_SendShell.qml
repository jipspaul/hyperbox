// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtQuick
import QtTest
import Hyperbox.Ui
import "support"

// A SendShell draws a Surface exactly at its end (t = 1), with the card and the popover look in
// every theme, and its outgoing content exactly as it was at its start (t = 0): the real items
// take its place with no seam. Its way follows the spring, and it lasts the spring's duration;
// finish(), a hide or a hidden window end it at once, once.
// tst_SendShellScaled runs it at a desktop scale of 1.6, where the offscreen window draws only its
// bottom left 800 x 500 px: every part the test reads sits there, on multiples of 5 px (whole
// device pixels at 1.6).
Item {
    id: test
    readonly property bool busy: driver.busy
    readonly property real dpr: Window.window?.devicePixelRatio ?? 1
    property var shell: null
    property int finishedCount: 0

    function check(ok, what) {
        if (!ok) driver.fail(what)
    }
    // The worst channel difference between two rects of the grab (logical px, the same size),
    // skipping the pixels `skip(x, y)` names (in px from the rect's top left).
    function worst(img, a, b, skip) {
        let most = 0, where = ""
        const w = Math.round(a.width * dpr), h = Math.round(a.height * dpr)
        for (let y = 0; y < h; y++) {
            for (let x = 0; x < w; x++) {
                if (skip && skip(x / dpr, y / dpr)) continue
                const ax = Math.round(a.x * dpr) + x, ay = Math.round(a.y * dpr) + y
                const bx = Math.round(b.x * dpr) + x, by = Math.round(b.y * dpr) + y
                const d = Math.max(Math.abs(img.red(ax, ay) - img.red(bx, by)),
                                   Math.abs(img.green(ax, ay) - img.green(bx, by)),
                                   Math.abs(img.blue(ax, ay) - img.blue(bx, by)))
                if (d > most) {
                    most = d
                    where = (x / dpr).toFixed(1) + "," + (y / dpr).toFixed(1) + " " + img.pixel(ax, ay) + " vs " + img.pixel(bx, by)
                }
            }
        }
        return { most, where }
    }
    // The 1 px edge of a rounded rect (w x h, radius r) that starts `margin` px into the compared
    // area: its ring outside and its highlight inside, where two renderers antialias apart. On a
    // whole pixel grid the straight parts are exact, so there only the corners' arcs are skipped.
    function onEdge(x, y, margin, w, h, r) {
        const px = x - margin, py = y - margin
        const qx = Math.abs(px - w / 2) - w / 2 + r, qy = Math.abs(py - h / 2) - h / 2 + r
        const d = Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - r
        if (d < -2.5 || d > 2.5) return false
        return dpr !== 1 || (qx > 0 && qy > 0)
    }
    function wayOf(spring, t) {
        if (t >= 1) return 1
        const w = 2 * Math.PI / spring.response * spring.duration / 1000 * t, z = spring.damping
        if (z >= 0.9999) return 1 - Math.exp(-w) * (1 + w)
        const damped = Math.sqrt(1 - z * z)
        return 1 - Math.exp(-z * w) * (Math.cos(damped * w) + z / damped * Math.sin(damped * w))
    }

    Rectangle { anchors.fill: parent; color: Theme.canvas }
    // The end the shell must equal: a Surface at `end`.
    readonly property rect end: Qt.rect(80, 380, 240, 100)
    readonly property rect twin: Qt.rect(480, 380, 240, 100)
    Surface {
        id: reference
        x: test.end.x
        y: test.end.y
        width: test.end.width
        height: test.end.height
    }
    // An opaque source for the start: a card with words and shapes.
    Rectangle {
        id: source
        x: 100
        y: 600
        width: 250
        height: 150
        radius: Theme.radiusLg
        color: Theme.surfaceCard
        Label { x: 18; y: 16; text: "Thursday is best for me"; style: Theme.text.body; color: Theme.fg }
        Rectangle { x: 18; y: 60; width: 120; height: 40; radius: 6; color: Theme.accentSolid }
        Rectangle { x: 150; y: 60; width: 40; height: 70; color: Theme.danger }
    }
    ShaderEffectSource {
        id: still
        x: -2000
        width: source.width
        height: source.height
        sourceItem: source
        textureSize: Qt.size(Math.round(source.width * test.dpr), Math.round(source.height * test.dpr))
    }
    Item { id: stage; anchors.fill: parent }
    OpacityAnimator { id: early; target: markEarly; from: 1; to: 0.5 }
    OpacityAnimator { id: late; target: markLate; from: 1; to: 0.5 }
    Rectangle { id: markEarly; width: 1; height: 1 }
    Rectangle { id: markLate; width: 1; height: 1 }
    TestResult { id: result }

    Component {
        id: shellComponent
        SendShell { onFinished: test.finishedCount++ }
    }
    function make(properties) {
        shell?.destroy()
        shell = shellComponent.createObject(stage, properties)
    }
    // Every theme with both looks: the card (radius 12) and the popover (radius 16).
    readonly property var ends: {
        const all = []
        for (const theme of Theme.themes) all.push([theme, "card"], [theme, "popover"])
        return all
    }
    property int endStep: 0
    function showEnd() {
        const [theme, look] = ends[endStep]
        Theme.current = theme
        const card = look === "card"
        reference.level = card ? Theme.shadow.card : Theme.shadow.popover
        reference.radius = card ? Theme.radiusLg : Theme.radiusXl
        reference.color = card ? Theme.surfaceCard : Theme.surfaceRaised
        make({
            from: Qt.rect(600, 700, 120, 40), to: twin,
            fromRadius: card ? Theme.radiusXl : Theme.radiusLg, toRadius: reference.radius,
            fromColor: card ? Theme.surfaceRaised : Theme.surfaceCard, toColor: reference.color,
            fromLevel: card ? Theme.shadow.popover : Theme.shadow.card, toLevel: reference.level,
            t: 1
        })
    }
    function checkEnd() {
        const [theme, look] = ends[endStep]
        const reach = shell.reach
        const grow = r => Qt.rect(r.x - reach, r.y - reach, r.width + 2 * reach, r.height + 2 * reach)
        const r = reference.radius
        const img = result.grabImage(test)
        const off = worst(img, grow(end), grow(twin),
                          (x, y) => onEdge(x, y, reach, end.width, end.height, r))
        check(off.most <= 2, theme + " " + look + ": at t = 1 the shell draws the Surface, off by " + off.most + " at " + off.where)
    }

    StepDriver {
        id: driver
        timeout: 20000
        steps: [
            { what: "the first end", then: () => { Theme.motionScale = 1; test.showEnd() } },
            ...Array.from({ length: test.ends.length }, (_, i) => ({
                what: "t = 1 equals the Surface: " + test.ends[i].join(" "),
                then: () => {
                    test.checkEnd()
                    if (++test.endStep < test.ends.length) test.showEnd()
                }
            })),
            { what: "the start: the outgoing content at its place, at t = 0",
              then: () => {
                  Theme.current = "dark"
                  test.make({
                      from: Qt.rect(450, 600, 250, 150), to: Qt.rect(500, 400, 200, 40),
                      fromRadius: Theme.radiusLg, toRadius: Theme.radiusXl, fromLevel: null, toLevel: Theme.shadow.popover,
                      fromColor: Theme.surfaceRaised, toColor: Theme.surfaceRaised,
                      outgoing: still, outgoingSize: Qt.size(250, 150), t: 0
                  })
              } },
            { what: "t = 0 equals the source",
              then: () => {
                  const img = result.grabImage(test)
                  const off = test.worst(img, Qt.rect(100, 600, 250, 150), Qt.rect(450, 600, 250, 150),
                                         (x, y) => test.onEdge(x, y, 0, 250, 150, Theme.radiusLg))
                  test.check(off.most <= 2, "at t = 0 the shell shows its source, off by " + off.most + " at " + off.where)
                  // Half way in time, the surface is where the spring is.
                  test.make({
                      from: Qt.rect(50, 320, 200, 60), to: Qt.rect(550, 320, 200, 60),
                      fromLevel: null, toLevel: null, fromColor: "#ff0000", toColor: "#ff0000", t: 0.3
                  })
              } },
            { what: "at t = 0.3 the surface is where the spring is",
              then: () => {
                  const img = result.grabImage(test)
                  const p = test.wayOf(Theme.spring.shell, 0.3)
                  const left = 50 + 500 * p
                  let found = -1
                  const row = Math.round(350 * test.dpr)
                  for (let x = 0; x < img.width && found < 0; x++)
                      if (img.red(x, row) > 250 && img.green(x, row) < 5) found = x / test.dpr
                  test.check(Math.abs(found - left) <= 1, "the surface's left edge is at " + left.toFixed(1) + " (the spring's " + p.toFixed(4) + "), found " + found)
                  // The motion: it lasts the spring's duration (against references started with it).
                  test.make({ from: Qt.rect(50, 320, 200, 60), to: Qt.rect(550, 320, 200, 60) })
                  test.finishedCount = 0
                  early.duration = 0.9 * Theme.spring.shell.duration
                  late.duration = 1.1 * Theme.spring.shell.duration
                  test.shell.start()
                  early.start()
                  late.start()
              } },
            { what: "the motion ends after 0.9 and before 1.1 of the spring's duration", layout: false,
              until: () => test.finishedCount > 0,
              then: () => {
                  test.check(!early.running, "the motion ended before 0.9 of " + Theme.spring.shell.duration + " ms")
                  test.check(late.running, "the motion ended after 1.1 of " + Theme.spring.shell.duration + " ms")
                  test.check(test.shell.t === 1 && !test.shell.running, "at its end t is 1")
                  test.finishedCount = 0
                  test.shell.start()
              } },
            { what: "finish() ends it at once, once", layout: false,
              then: () => {
                  test.shell.finish()
                  test.shell.finish()
                  test.check(test.finishedCount === 1 && test.shell.t === 1 && !test.shell.running, "finish() ends the motion once at t = 1: ended " + test.finishedCount + " times, t " + test.shell.t + ", running " + test.shell.running)
                  test.finishedCount = 0
                  test.shell.start()
              } },
            { what: "a hidden shell ends at once", layout: false,
              then: () => {
                  stage.visible = false
                  test.check(test.finishedCount === 1 && test.shell.t === 1 && !test.shell.running, "a hidden shell ends at t = 1")
                  stage.visible = true
                  test.finishedCount = 0
                  test.shell.start()
              } },
            { what: "a shell in a window that hides ends at once", layout: false,
              then: () => {
                  test.Window.window.hide()
                  test.check(test.finishedCount === 1 && test.shell.t === 1 && !test.shell.running, "a shell in a hidden window ends at t = 1")
                  test.Window.window.show()
              } },
            { what: "references end", until: () => !late.running },
        ]
    }
}
