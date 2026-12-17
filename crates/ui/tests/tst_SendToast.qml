// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtQuick
import QtTest
import Hyperbox.Ui
import "support"

// Run by crates/app/tests/qml.rs. SendToast, a send's pill, and the Toast hooks it stands on:
// - With `sendRecord` it has no lifetime and stays open at 0; Undo and Esc leave it open, and Esc
//   gives the focus back. The seconds and the share left follow `countdownLeft`; the track runs
//   by itself between ticks, holds while the pill is hovered, focused or `held`, and runs on after;
//   a countdown held or ended before its pill opens shows where it is once the pill is laid out.
// - A pill that lands with more time than its window (the fold's) shows the window's seconds and
//   a full track until then.
// - pressUndo fills the track again over 240 ms, turns the plane and fades the seconds, and ticks
//   then move nothing; launch sends the plane off and fades the track; retext and show bring the
//   icon back and speak once each; the window's end fades the seconds where they are.
// - The track sits in the content layer, apart from the surface; quietOpen and quietClose have no
//   motion, and quietOpen shows the card at full opacity after an exit; at motion scale 0 there is
//   no track and no roll.
// - `edge` makes a SendEdge over the whole pill, at its radius, until its light has gone; a pill
//   that closes while its rim is lit lets the edge go with no error.
// - errorLine is one line, 40 px high, with no Dismiss and no width limit.
// - With `sendRecord` false the same object is the plain Toast: its pixels in the plain, error and
//   inverse tones equal Toast's, and it closes after duration-toast-life.
// Motions are timed against reference animators of 0.9 and 1.1 of them (40 ms off at least),
// started in the same step (the env line puts both threads on the wall clock).
Item {
    id: test
    width: 1200
    height: 700
    readonly property bool busy: driver.busy || plainShownAt > 0 && plainClosedAt === 0

    function check(ok, what) {
        if (!ok) console.error("FAIL: " + what)
    }
    function find(item, pred) {
        if (pred(item)) return item
        for (const child of item.children) {
            const found = find(child, pred)
            if (found) return found
        }
        return null
    }
    TestResult { id: result }
    TestEvent { id: events }

    Rectangle {
        anchors.fill: parent
        color: Theme.canvas
    }
    TextField { id: home; x: 40; y: 20; width: 320; label: "Search" }

    property int spoken: 0
    property string lastSpoken
    property int actions: 0
    property int dismissals: 0
    property int closings: 0
    Item {
        x: 0
        y: 80
        width: 600
        height: 120
        SendToast {
            id: pill
            onAnnounced: text => {
                test.spoken++
                test.lastSpoken = text
            }
            onActionClicked: test.actions++
            onDismissed: test.dismissals++
            onClosed: test.closings++
        }
    }

    // A send pill that turns into a plain toast: Archived lives duration-toast-life.
    property real plainShownAt: 0
    property real plainClosedAt: 0
    Item {
        x: 600
        y: 80
        width: 600
        height: 120
        SendToast {
            id: plain
            onClosed: test.plainClosedAt = Date.now()
        }
    }

    // Pills whose countdown holds, or ended, before they open: their track takes its place as the
    // pill is laid out.
    Item {
        x: 0
        y: 500
        width: 600
        height: 120
        SendToast { id: heldEarly; message: "Sending “Car for Friday”"; icon: "send"; forceState: "hover" }
    }
    Item {
        x: 600
        y: 500
        width: 600
        height: 120
        SendToast { id: endedEarly; message: "Sending “Q4 offsite”"; icon: "send" }
    }
    // A failed pill that closes at once while its rim fades.
    Item {
        y: 600
        width: 600
        height: 100
        SendToast { id: rimmed }
    }

    // The same toasts, a Toast and a plain SendToast side by side, for their pixels.
    Repeater {
        id: pairs
        model: [{ tone: "", message: "Archived “Car for Friday”", action: "Undo", icon: "check" },
                { tone: "error", message: "Hyperbox could not move 3 threads to Travel. The server did not answer.", action: "Try again", icon: "check" },
                { tone: "inverse", message: "Hyperbox 0.2 is ready", action: "Restart", icon: "download" }]
        delegate: Item {
            required property var modelData
            required property int index
            readonly property alias base: baseToast
            readonly property alias send: sendToast
            y: 220 + index * 90
            width: 1200
            height: 90
            Item {
                width: 600
                height: 90
                Toast { id: baseToast; tone: modelData.tone; message: modelData.message; action: modelData.action; icon: modelData.icon; kbd: "Z" }
            }
            Item {
                x: 600
                width: 600
                height: 90
                SendToast { id: sendToast; tone: modelData.tone; message: modelData.message; action: modelData.action; icon: modelData.icon; kbd: "Z" }
            }
        }
    }
    // 0 when two toasts' cards draw the same pixels, else the largest difference of one channel.
    // The walk runs only when they differ: a long walk blocks the GUI thread, and the clocks of
    // the motions with it.
    function pixelsOff(a, b) {
        const ia = result.grabImage(a.contentItem), ib = result.grabImage(b.contentItem)
        if (ia.width !== ib.width || ia.height !== ib.height) return 255
        if (ia.equals(ib)) return 0
        let most = 0
        for (let y = 0; y < ia.height; ++y)
            for (let x = 0; x < ia.width; ++x)
                for (const channel of ["red", "green", "blue"])
                    most = Math.max(most, Math.abs(ia[channel](x, y) - ib[channel](x, y)))
        return most
    }
    function edgeOf(toast) {
        return test.find(toast.contentItem, i => i.dark !== undefined && i.capped !== undefined)
    }
    // The track's fill, in px, read from the screen along its second row: the pixels nearer the
    // fill's color than the track's.
    function filled(toast) {
        const image = result.grabImage(test)
        const track = toast.track
        const p = track.mapToItem(test, 0, 1)
        const half = (Qt.color(Theme.fgMuted).r + Qt.color(Theme.line).r) * 255 / 2
        let count = 0
        for (let x = 0; x < track.width; ++x)
            if (image.red(p.x + x, p.y) > half) count++
        return count
    }

    // References for the timing, 0.9 and 1.1 of a motion, and 40 ms off at least (a frame of a
    // busy machine can take 30 ms): they stand still, so only their running time counts. Each
    // notes, as it ends, whether the motion still ran.
    Item { id: anchor }
    property var early: ({})
    property var late: ({})
    function reference(name, ms, running) {
        const margin = Math.max(0.1 * ms, 40)
        for (const [duration, notes] of [[ms - margin, test.early], [ms + margin, test.late]]) {
            const ref = Qt.createQmlObject(`import QtQuick; OpacityAnimator { from: 1; to: 1; duration: ${Math.round(duration)} }`, test)
            ref.target = anchor
            ref.finished.connect(() => notes[name] = running())
            ref.start()
        }
    }
    property var at: ({})

    Component.onCompleted: {
        Theme.motionScale = 1
        home.input.forceActiveFocus(Qt.TabFocusReason)
        pill.retext("Sending “Car for Friday”", "send", "Undo", "", "Z")
        check(test.spoken === 0, "a toast that does not show is heard as it opens, not as it takes its sentence")
        pill.countdownWindow = 10000
        pill.countdownLeft = 7300
        pill.sendRecord = true
        pill.show()
        // No action: one toast at a time takes F6.
        plain.retext("Sending “Q4 offsite”", "send")
        plain.countdownLeft = 4000
        plain.sendRecord = true
        plain.show()
        for (let i = 0; i < pairs.count; ++i) {
            pairs.itemAt(i).base.open()
            pairs.itemAt(i).send.open()
        }
        for (const [toast, left] of [[heldEarly, 7300], [endedEarly, 0]]) {
            toast.countdownWindow = 10000
            toast.countdownLeft = left
            toast.sendRecord = true
            toast.show()
        }
    }

    StepDriver {
        id: driver
        timeout: 4000
        steps: [
            { what: "a plain SendToast and a Toast draw the same pixels",
              until: () => pairs.count === 3 && [0, 1, 2].every(i => pairs.itemAt(i).base.opened && pairs.itemAt(i).send.opened),
              then: () => {
                  for (let i = 0; i < pairs.count; ++i) {
                      const off = test.pixelsOff(pairs.itemAt(i).base, pairs.itemAt(i).send)
                      check(off <= 2, `the "${pairs.itemAt(i).base.tone}" tone: a SendToast with no send is a Toast, off by ${off}`)
                      pairs.itemAt(i).base.close()
                      pairs.itemAt(i).send.close()
                  }
              } },
            { what: "a countdown held, or ended, before its pill opened shows where it is", until: () => heldEarly.opened && endedEarly.opened,
              then: () => {
                  const want = 1 + 0.73 * (heldEarly.track.width - 1)
                  check(!heldEarly.track.running && Math.abs(test.filled(heldEarly) - want) <= 1, `held at 0.73: ${test.filled(heldEarly)} px, want ${want}`)
                  check(endedEarly.track.visible && test.filled(endedEarly) === 0, "ended: an empty track, got " + test.filled(endedEarly) + " px")
                  heldEarly.close()
                  endedEarly.close()
              } },
            { what: "the pill opens with its countdown", until: () => pill.opened && [0, 1, 2].every(i => !pairs.itemAt(i).base.visible && !pairs.itemAt(i).send.visible)
                                                                    && !heldEarly.visible && !endedEarly.visible,
              then: () => {
                  check(!pill.timed && pill.keepOpenAtEnd && !pill.closeOnAction && !pill.escDismisses, "a send's pill has no lifetime and keeps Undo and Esc")
                  check(pill.lifetime === 10000 && Math.abs(pill.remaining - 0.73) < 1e-9 && pill.secondsLeft === 8,
                        `7.3 s left of 10 s: 0.73 and 8 s, got ${pill.remaining} and ${pill.secondsLeft}`)
                  check(pill.seconds.visible && pill.seconds.value === 8, "the seconds show 8, got " + pill.seconds.value)
                  check(test.spoken === 1 && test.lastSpoken === "Sending. Undo is available for 8 seconds."
                        && pill.contentItem.Accessible.name === test.lastSpoken, `screen readers hear the fixed sentence once, got ${test.spoken}: ${test.lastSpoken}`)
                  check(pill.glyph.visible && pill.glyph.name === "send" && !pill.iconItem.visible, "the plane is the glyph, in place of the Icon")
                  check(pill.track.visible && pill.track.running, "the track runs")
                  check(test.find(pill.contentLayer, i => i === pill.track) !== null, "the track is in the content layer")
                  // The fill moves from where it landed and never runs ahead of the clock; the
                  // render thread may draw behind a busy machine's clock while the test grabs.
                  const drawn = test.filled(pill), now = 1 + pill.track.share() * (pill.track.width - 1)
                  const landed = 1 + 0.73 * (pill.track.width - 1)
                  check(drawn >= now - 2 && drawn < landed - 2, `the running fill moves from ${landed} px toward the clock's ${now}, got ${drawn}`)
                  check(test.find(pill.contentLayer, i => i === pill.contentItem.background) === null && pill.contentItem.background.visible,
                        "the content layer holds no surface")
                  pill.surfaceShown = false
                  check(!pill.contentItem.background.visible && pill.contentLayer.visible, "surfaceShown hides the surface, not the content")
                  pill.surfaceShown = true
                  test.at.share = pill.track.share()
                  pill.countdownLeft = 6999
              } },
            { what: "a tick: the seconds change, nothing is said, the track runs on",
              then: () => {
                  check(pill.secondsLeft === 7 && pill.seconds.value === 7, "6.999 s left shows 7 s, got " + pill.seconds.value)
                  check(test.spoken === 1, "a tick says nothing")
                  check(pill.track.running && pill.track.share() < test.at.share, "the track runs on, " + pill.track.share())
                  pill.forceState = "hover"
              } },
            { what: "hover holds the track",
              then: () => {
                  check(pill.paused && pill.track.held && !pill.track.running, "a hovered pill holds its track")
                  test.at.share = pill.track.share()
                  test.at.time = Date.now()
              } },
            { what: "it stays held", until: () => Date.now() - test.at.time > 150,
              then: () => {
                  check(pill.track.share() === test.at.share, "the held share does not move")
                  const want = 1 + test.at.share * (pill.track.width - 1)
                  check(Math.abs(test.filled(pill) - want) <= 1, `the held fill shows its share: ${test.filled(pill)} px, want ${want}`)
                  pill.forceState = ""
              } },
            { what: "it runs on after the hover",
              then: () => {
                  check(!pill.paused && pill.track.running && !pill.track.held, "the track runs again")
                  pill.held = true
              } },
            { what: "held holds it too",
              then: () => {
                  check(pill.paused && pill.track.held, "held, as the quit question, holds the track")
                  pill.held = false
                  events.keyClick(Qt.Key_F6, Qt.NoModifier, -1)
              } },
            { what: "F6 moves the focus to Undo", until: () => pill.actionItem.activeFocus,
              then: () => {
                  check(pill.track.held, "the focus holds the track")
                  events.keyClick(Qt.Key_Escape, Qt.NoModifier, -1)
              } },
            { what: "Esc keeps the pill and gives the focus back",
              then: () => {
                  check(pill.opened && test.dismissals === 0, "Esc does not dismiss a send's pill")
                  check(home.input.activeFocus, "the focus is back in the search field")
                  check(pill.seconds.value === 7 && pill.track.running, "the countdown goes on")
                  events.mouseClick(pill.actionItem, 10, 10, Qt.LeftButton, Qt.NoModifier, -1)
              } },
            { what: "Undo leaves the pill open",
              then: () => {
                  check(test.actions === 1 && pill.opened, "Undo sends actionClicked, and the pill stays for the way back")
                  home.input.forceActiveFocus(Qt.TabFocusReason)
                  pill.pressUndo()
                  test.reference("rewind", 240, () => pill.track.running)
              } },
            { what: "the track fills again over 240 ms", layout: false, until: () => "rewind" in test.late,
              then: () => {
                  check(test.early.rewind === true && test.late.rewind === false, `the track fills again over 240 ms: running just before its end ${test.early.rewind}, just after it ${test.late.rewind}`)
                  check(!pill.track.running && pill.track.share() === 1, "full")
                  check(pill.glyph.flip === -1 && pill.seconds.opacity === 0, "the plane points back and the seconds faded")
                  pill.countdownLeft = 5999
              } },
            { what: "after Undo, ticks move nothing",
              then: () => {
                  check(pill.track.share() === 1 && !pill.track.running && pill.seconds.value === 7, "the pill holds as it is")
                  check(test.filled(pill) === pill.track.width, "the track shows full, " + test.filled(pill) + " of " + pill.track.width)
                  pill.countdownLeft = -1
                  test.at.spoken = test.spoken
                  pill.retext("Sending “Car for Friday”", "send", "", "")
              } },
            { what: "a new sentence: said once, the icon at rest, no seconds",
              then: () => {
                  check(test.spoken === test.at.spoken + 1 && test.lastSpoken === "Sending “Car for Friday”" && pill.contentItem.Accessible.name === test.lastSpoken,
                        "retext says the new sentence once, got " + (test.spoken - test.at.spoken) + ": " + test.lastSpoken)
                  check(pill.glyph.flip === 1 && pill.seconds.opacity === 1 && !pill.seconds.visible && !pill.track.visible, "the plane at rest; no seconds and no track")
                  check(pill.kbd === "" && pill.action === "", "the old action and its keys are gone")
                  check(test.edgeOf(pill) === null, "no edge is made before one is set")
                  pill.edge = "sending"
                  test.at.edgeAt = Date.now()
              } },
            // An edge cleared before its light came in goes at once: it showed nothing yet.
            { what: "the rim lights", until: () => Date.now() - test.at.edgeAt > 400,
              then: () => {
                  const edge = test.edgeOf(pill)
                  check(edge && edge.mode === "sending" && edge.radius === Theme.radiusXl, "the pill's edge sends, at the pill's radius")
                  check(edge && edge.width === pill.contentItem.width && edge.height === pill.contentItem.height, "the edge is over the whole pill")
                  check(edge && edge.parent.z > pill.contentLayer.z, "the edge is over the content")
                  pill.edge = ""
                  check(test.edgeOf(pill) === edge && edge.mode === "", "the edge stays while its light fades")
              } },
            { what: "then its edge goes", until: () => test.edgeOf(pill) === null,
              then: () => {
                  // The engine's window holds the fold too: the pill lands with more than its own
                  // (here 10 s more, so a busy machine still looks while the fill waits).
                  pill.countdownLeft = 20000
                  test.at.time = Date.now()
              } },
            { what: "a new countdown lands whole", until: () => pill.track.running && Date.now() - test.at.time > 300,
              then: () => {
                  check(pill.remaining === 1 && pill.secondsLeft === 10 && pill.seconds.visible && pill.seconds.value === 10,
                        `20 s left of a 10 s window shows 10 s and all of it, got ${pill.seconds.value} and ${pill.remaining}`)
                  check(pill.track.share() === 1 && test.filled(pill) === pill.track.width, "the track stays full until the window's own time")
                  pill.launch()
                  test.reference("fade", 160, () => pill.track.fading)
                  test.reference("launch", 220, () => pill.glyph.moving)
              } },
            { what: "the plane leaves and the track fades", layout: false, until: () => "fade" in test.late && "launch" in test.late,
              then: () => {
                  check(test.early.fade === true && test.late.fade === false, `the track fades over 160 ms: running just before its end ${test.early.fade}, just after it ${test.late.fade}`)
                  check(test.early.launch === true && test.late.launch === false, `the plane leaves over 220 ms: running just before its end ${test.early.launch}, just after it ${test.late.launch}`)
                  check(pill.track.opacity === 0, "the track faded")
                  pill.countdownLeft = 0
              } },
            { what: "the window ended: the pill stays, the seconds fade where they are", until: () => !pill.track.running,
              then: () => {
                  check(pill.opened && pill.remaining === 0 && pill.secondsLeft === 0, "open at 0")
                  check(pill.seconds.visible && pill.seconds.value === 10, "the seconds keep their room and their figure")
                  test.at.width = pill.width
                  pill.countdownLeft = -1
              } },
            { what: "until its next sentence",
              then: () => {
                  check(pill.width === test.at.width, "the pill keeps its size until its next sentence")
                  test.at.closings = test.closings
                  pill.quietClose()
                  check(!pill.visible && test.closings === test.at.closings + 1, "quietClose closes at once")
                  pill.open()
              } },
            { what: "it opens with its motion", until: () => pill.opened, then: () => pill.close() },
            { what: "and closes with its motion", until: () => test.closings === test.at.closings + 2,
              then: () => {
                  check(pill.contentItem.opacity === 0, "the exit leaves the card at opacity 0")
                  pill.quietOpen()
                  check(pill.opened && pill.contentItem.opacity === 1 && pill.contentItem.y === 0, "quietOpen opens at once, at full opacity, in place")
                  Theme.motionScale = 0
                  pill.countdownLeft = 4000
              } },
            { what: "at motion scale 0: no track, no roll",
              then: () => {
                  check(!pill.track.visible && !pill.track.running, "no track at motion scale 0")
                  pill.countdownLeft = 2999
                  const rolls = []
                  for (let i = 0; i < pill.seconds.data.length; ++i)
                      if (pill.seconds.data[i] instanceof ParallelAnimation) rolls.push(pill.seconds.data[i])
                  check(rolls.length === 1 && !rolls[0].running && pill.seconds.value === 3, "the seconds change without a roll")
                  Theme.motionScale = 1
                  pill.countdownLeft = -1
                  test.at.spoken = test.spoken
                  pill.retext("Gmail rejected “Car for Friday” because it found a file it would not take from this account", "alert", "Open Outbox", "error")
                  pill.errorLine = true
              } },
            { what: "the error line",
              then: () => {
                  check(test.spoken === test.at.spoken + 1, "the error is said once")
                  const label = pill.messageItem
                  check(pill.contentItem.height === 40 && label.lineCount === 1 && !label.truncated, "one line, 40 px high, got " + pill.contentItem.height)
                  check(pill.contentItem.width > 560, "no width limit, got " + pill.contentItem.width)
                  check(!test.find(pill.contentItem, i => i.text === "Dismiss" && i.clicked !== undefined).visible, "no Dismiss")
                  check(pill.contentItem.Accessible.role === Accessible.AlertMessage, "an alert")
                  check(!pill.glyph.visible && pill.iconItem.visible && pill.iconItem.name === "alert", "the alert is the Icon")
                  pill.close()
                  check(plain.opened && !plain.timed, "the other pill waits with no lifetime")
                  // The same object, now a plain toast: nothing grabs the window while it lives,
                  // so its lifetime runs on an idle GUI thread.
                  plain.sendRecord = false
                  plain.countdownLeft = -1
                  plain.retext("Archived “Q4 offsite”", "check")
                  plain.show()
                  test.plainShownAt = Date.now()
              } },
            { what: "the plain toast closes after duration-toast-life", timeout: 8000, until: () => test.plainClosedAt > 0,
              then: () => {
                  const lived = test.plainClosedAt - test.plainShownAt
                  check(plain.timed && plain.lifetime === Theme.timing.durationToastLife, "a plain toast has a lifetime")
                  check(lived >= Theme.timing.durationToastLife - 50 && lived <= Theme.timing.durationToastLife + 600,
                        "it closed after duration-toast-life, after " + lived + " ms")
                  rimmed.retext("Gmail rejected “Car for Friday”", "alert", "Open Outbox", "error")
                  rimmed.errorLine = true
                  rimmed.sendRecord = true
                  rimmed.show()
              } },
            { what: "a failed pill's rim lights", until: () => rimmed.opened,
              then: () => {
                  rimmed.edge = "failed"
                  test.at.rimAt = Date.now()
              } },
            // Closed at once while its rim fades, the pill puts the light out inside the edge's own
            // update: the edge goes after that update, with no error.
            { what: "the pill closes at once as its rim fades", until: () => Date.now() - test.at.rimAt > 500,
              then: () => {
                  check(test.edgeOf(rimmed) !== null, "the failed rim is lit")
                  rimmed.edge = ""
                  rimmed.quietClose()
              } },
            { what: "then its edge goes", until: () => test.edgeOf(rimmed) === null },
        ]
    }
}
