import QtQuick
import Hyperbox.Ui

// The undo window under a send's pill (.hb-toast__track): a 2 px line whose fg-muted fill empties
// from the right, linearly, as the time runs out. The fill moves in a clip on the render thread
// (an XAnimator): the toast's old line was a scale bound to a GUI animation, which synced the
// scene graph on every frame.
// Where the fill is comes from the wall clock, not from the animator, whose value the GUI thread
// cannot read while it runs: a hold, a hidden track, a new width or a late tick never loses its
// place.
//     CountdownTrack { window: 10000 }
//     track.reset(1); track.run(left)      // empties in `left` ms, full until `left` ≤ window
Item {
    id: root

    // A full track's time, in ms.
    property real window: Theme.timing.durationUndoSend
    // The fill moves (run), or comes back to full (rewind).
    readonly property bool running: runner.running || rewinder.running
    readonly property bool fading: fader.running
    // Stopped by hold(), until resume() or a new run.
    readonly property bool held: _held

    implicitHeight: 2

    // The share of the window the fill shows now, 0..1.
    function share() { return shareAt(Date.now()) }
    // The fill at `value` of the window, still, and the track fully shown.
    function reset(value) {
        stopMotion()
        fader.stop()
        opacity = 1
        _from = Math.max(0, Math.min(1, value))
        _moving = false
        _held = false
        place()
    }
    // The fill empties in `left` ms from where it is, so a later tick never makes it jump. A full
    // fill with more than the window left stays full for the difference: the fold's time.
    function run(left) {
        const now = Date.now()
        if (_moving && Math.abs(now + left - _end) <= 30) return
        const from = shareAt(now)
        _held = false
        if (left <= 0) {
            _from = 0
            _moving = false
        } else {
            _from = from
            _end = now + left
            _start = from >= 1 && left > window ? _end - window : now
            _moving = true
        }
        place()
    }
    // Stops where it is.
    function hold() {
        if (!_moving) return
        const now = Date.now()
        _heldLeft = Math.max(0, _end - now)
        _from = shareAt(now)
        _moving = false
        _held = true
        place()
    }
    // Runs on from where it holds, over the time it had left.
    function resume() {
        if (_held) run(_heldLeft)
    }
    // Back to full over 240 ms (an Undo gives the time back), then still.
    function rewind() {
        const from = share()
        _from = 1
        _moving = false
        _held = false
        place()
        if (!animates()) return
        rewinder.from = xFor(from)
        rewinder.start()
    }
    // Fades out over 160 ms (the window ended and the send leaves).
    function fadeOut() {
        if (!animates()) {
            opacity = 0
            return
        }
        fader.start()
    }

    // The model: the share is _from until _start, then falls linearly to 0 at _end (Date.now()
    // ms). A still fill stays at _from.
    property real _from: 1
    property real _start: 0
    property real _end: 0
    property bool _moving: false
    property bool _held: false
    property real _heldLeft: 0
    // The round cap at the left end shows while the fill does.
    property bool _filled: true

    function shareAt(t) {
        if (!_moving || t <= _start) return _from
        if (t >= _end) return 0
        return _from * (_end - t) / (_end - _start)
    }
    function animates() { return Theme.motionScale > 0 && visible }
    // The fill's place in its clip for a share: the clip starts 1 px in, under the cap.
    function xFor(share) { return -(1 - share) * clip.width }
    function stopMotion() {
        runner.stop()
        rewinder.stop()
    }
    // Shows the model: the fill where it is now, moving on the render thread while it runs. A
    // hidden track shows nothing; it takes its place again as it shows.
    function place() {
        stopMotion()
        if (!visible) return
        const now = Date.now()
        const at = shareAt(now)
        fill.x = xFor(at)
        _filled = at > 0
        if (!_moving || at <= 0 || !animates()) return
        const left = _end - now
        runner.from = fill.x
        runner.duration = left
        runner.easing.bezierCurve = Motion.delayed(Theme.easing.linear, Math.max(0, _start - now), left)
        runner.start()
    }

    onWidthChanged: place()
    onVisibleChanged: {
        if (!visible && fader.running) {
            fader.stop()
            opacity = 0
        }
        place()
    }
    Connections {
        target: Theme
        function onMotionScaleChanged() { root.place() }
    }

    Rectangle {
        anchors.fill: parent
        radius: 1
        color: Theme.line
    }
    Rectangle {
        visible: root._filled
        width: 2
        height: parent.height
        radius: 1
        color: Theme.fgMuted
    }
    Item {
        id: clip
        x: 1
        width: parent.width - 1
        height: parent.height
        clip: true

        Rectangle {
            id: fill
            width: clip.width
            height: parent.height
            radius: 1
            color: Theme.fgMuted
        }
    }

    XAnimator {
        id: runner
        target: fill
        to: root.xFor(0)
        easing.type: Easing.BezierSpline
        onFinished: root._filled = root.share() > 0
    }
    XAnimator {
        id: rewinder
        target: fill
        to: 0
        duration: 240
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0, 0, 0, 1, 1, 1]
    }
    OpacityAnimator {
        id: fader
        target: root
        from: 1
        to: 0
        duration: 160
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.easing.linear
    }
}
