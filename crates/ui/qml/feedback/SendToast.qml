import QtQuick
import QtQuick.Layouts
import Hyperbox.Ui

// The toast of a slot that can carry a send: the app's, and each compose window's. While
// `sendRecord` is true it is a send's pill (artboards SendStates): it has no lifetime and stays open at 0
// until its host closes it, and Undo and Esc leave it open. While `countdownLeft` runs it shows
// the seconds after the message and the undo window's track under it; a hover, the focus or
// `held` holds them. Its send and check icons are a SendGlyph, and `edge` lights its rim. With
// `sendRecord` false it is the plain Toast: Archived, Draft saved, errors and the update offer
// behave as they always did.
//     toast.message = qsTr("Sending “%1”").arg(subject); toast.icon = "send"
//     toast.action = qsTr("Undo"); toast.kbd = "Z"
//     toast.countdownWindow = 10000; toast.countdownLeft = left; toast.sendRecord = true
//     toast.quietOpen()       // or show(); retext() gives an open pill a new sentence
// Set the countdown before the pill shows: screen readers hear its seconds as it shows.
Toast {
    id: control

    // The slot shows a send.
    property bool sendRecord: false
    // The undo window left, in ms, when it is set; -1 when the pill counts nothing, 0 once the
    // window has ended. A new value once a second keeps it true; the track runs on by itself in
    // between and takes up a late value without a jump.
    property real countdownLeft: -1
    // The whole undo window, in ms: a full track. A pill lands with more than this left (the fold
    // is part of the engine's window), and shows a full track and these seconds until then.
    property real countdownWindow: Theme.timing.durationUndoSend
    // The light on the rim (SendEdge): "" | sending | queued | still | failed | sent.
    property string edge: ""

    // The seconds after the message (" · 7s").
    readonly property alias seconds: secondsItem
    // The undo window's line, in the content layer.
    readonly property alias track: trackItem
    // The send or check icon, for its motions: draw, flip, pop and launch.
    readonly property alias glyph: glyphItem
    readonly property bool counting: sendRecord && countdownLeft > 0

    timed: !sendRecord
    keepOpenAtEnd: sendRecord
    closeOnAction: !sendRecord
    escDismisses: !sendRecord
    lifetime: sendRecord ? countdownWindow
        : error ? Theme.timing.durationToastErrorLife
        : countdown ? countdownTime : Theme.timing.durationToastLife
    announce: qsTr("Sending. Undo is available for %1 seconds.").arg(secondsLeft)
    spoken: counting || countdown ? announce : message

    // The Undo, pressed whichever way (the button, Z): the button gives and comes back, the
    // track fills again, the plane turns to point back, the seconds fade. The pill
    // then holds as it is until it shows again or takes a new sentence.
    function pressUndo() {
        parts.givenBack = true
        if (Theme.motionScale === 0) return
        press.restart()
        trackItem.rewind()
        glyphItem.flipBack()
        figureFade.restart()
    }
    // The window has ended and the send leaves: the plane flies off and the track fades.
    function launch() {
        if (Theme.motionScale === 0) return
        glyphItem.launch()
        trackItem.fadeOut()
    }

    onSendRecordChanged: parts.sync(true)
    onCountdownLeftChanged: parts.sync(false)
    onCountdownWindowChanged: parts.sync(true)
    onPausedChanged: parts.sync(false)
    onAboutToShow: parts.renew(true)
    onRetexted: parts.renew(false)

    // The send's parts over the row, in the content layer: what a snapshot of the pill carries.
    Item {
        id: parts
        parent: control.contentLayer
        anchors.fill: parent

        // The last countdown value, to tell a new countdown from a tick.
        property real lastLeft: -1
        // Undo was pressed: the countdown's parts hold as they are.
        property bool givenBack: false
        // The figure the seconds show: the last whole second while the window ran.
        property int shownSeconds: 0

        function sync(fresh) {
            const left = control.sendRecord ? control.countdownLeft : -1
            if (control.sendRecord) control.remaining = left > 0 ? Math.min(1, left / control.countdownWindow) : 0
            const rising = left > lastLeft + 50
            lastLeft = left
            if (!control.sendRecord) {
                tail.visible = false
                givenBack = false
            }
            if (left < 0 || givenBack) return
            if (left > 0) {
                shownSeconds = control.secondsLeft
                tailFade.stop()
                tail.opacity = 1
                tail.visible = true
            } else if (tail.visible && !tailFade.running) {
                // The window ended: the seconds fade where they are, and keep their room until
                // the pill takes its next sentence, so it does not change size just before it.
                tailFade.duration = Theme.motionScale > 0 ? 120 : 200
                tailFade.start()
            }
            if (fresh || rising) trackItem.reset(Math.min(1, left / control.countdownWindow))
            if (left === 0) trackItem.run(0)
            else if (control.paused) trackItem.hold()
            else if (trackItem.held) trackItem.resume()
            else trackItem.run(left)
        }
        // A new sentence or a new show: the icon at rest, and the seconds only while they count.
        function renew(fresh) {
            givenBack = false
            press.stop()
            control.actionItem.scale = 1
            figureFade.stop()
            secondsItem.opacity = 1
            tailFade.stop()
            tail.opacity = 1
            tail.visible = control.counting
            glyphItem.rest()
            sync(fresh)
        }

        // .hb-toast__track: 16 px from the sides and 4 px from the bottom.
        CountdownTrack {
            id: trackItem
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 16; rightMargin: 16; bottomMargin: 4 }
            visible: control.sendRecord && Theme.motionScale > 0 && (control.countdownLeft >= 0 || fading)
            window: control.countdownWindow
        }
    }

    // " · 7s" after the message, in its row: tabular seconds that roll.
    RowLayout {
        id: tail
        parent: control.messageItem.parent
        Layout.alignment: Qt.AlignVCenter
        spacing: 0
        visible: false

        Label {
            id: dot
            style: control.messageItem.style
            color: control.messageItem.color
            text: " ·"
            Accessible.ignored: true
        }
        CountdownSeconds {
            id: secondsItem
            Layout.leftMargin: space.advanceWidth(" ")
            style: control.messageItem.style
            color: control.messageItem.color
            value: parts.shownSeconds
        }
        FontMetrics {
            id: space
            font: dot.font
        }
    }

    // The icon's cell holds the glyph in place of the Icon for send and check.
    readonly property bool glyphShown: sendRecord && !error && (icon === "send" || icon === "check")
    SendGlyph {
        id: glyphItem
        parent: control.iconItem.parent
        visible: control.glyphShown
        name: control.icon === "check" ? "check" : "send"
        // The Sent check is in success, as the status of a sent message.
        color: control.icon === "check" ? Theme.success : control.inverse ? Theme.fgOnPrimary : Theme.fgMuted
    }
    Binding {
        target: control.iconItem
        property: "visible"
        value: !control.glyphShown
    }

    // The rim's light, made while it is set and until it has faded and its seal has played. It
    // hides with the surface: while a shell draws the pill, a rim at the pill's new width would
    // show outside the shell.
    Loader {
        id: edgeLoader
        parent: control.contentItem
        anchors.fill: parent
        z: 1
        visible: control.surfaceShown
        // The light shows, or still fades out.
        property bool lit: false
        // An edge goes dark inside its own update (a pill that closes fades it at once), so it goes
        // on the next turn: not while that update still runs on it.
        function release() {
            if (item && item.dark)
                lit = false
        }
        active: control.edge !== "" || lit
        sourceComponent: SendEdge {
            mode: control.edge
            radius: Theme.radiusXl
            onDarkChanged: {
                if (dark)
                    Qt.callLater(edgeLoader.release)
                else
                    edgeLoader.lit = true
            }
            Component.onCompleted: edgeLoader.lit = !dark
        }
    }

    // The Undo button gives (0.94 in 70 ms) and comes back on the bouncy spring at 90 ms.
    SequentialAnimation {
        id: press
        ScaleAnimator {
            target: control.actionItem
            from: 1
            to: 0.94
            duration: 70
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0, 0, 0.58, 1, 1, 1]
        }
        ScaleAnimator {
            target: control.actionItem
            from: 0.94
            to: 1
            duration: 20 + Theme.spring.bouncy.duration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Motion.delayed(Theme.spring.bouncy.curve, 20, 20 + Theme.spring.bouncy.duration)
        }
    }
    OpacityAnimator {
        id: figureFade
        target: secondsItem
        from: 1
        to: 0
        duration: 120
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.easing.linear
    }
    OpacityAnimator {
        id: tailFade
        target: tail
        from: 1
        to: 0
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.easing.linear
    }
}
