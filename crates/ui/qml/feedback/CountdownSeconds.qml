import QtQuick
import Hyperbox.Ui

// The seconds of a countdown, "7s": tabular figures in a box at least 2.2ch wide, so the words
// beside it keep their place. Each new second rolls in from 5 px below over 180 ms (curve 0, 0,
// 0, 1) and the one before goes at once; a count that goes up (a new countdown) comes in still,
// and nothing rolls at motion scale 0. Screen readers skip it: its host says the time once.
//     CountdownSeconds { value: toast.secondsLeft }
Item {
    id: root

    property int value: 0
    property QtObject style: Theme.text.control
    property color color: Theme.fg

    implicitWidth: Math.max(figure.implicitWidth, 2.2 * metrics.advanceWidth("0"))
    implicitHeight: figure.implicitHeight
    Accessible.ignored: true

    property int _shown: 0
    Component.onCompleted: _shown = value
    onValueChanged: {
        if (value < _shown && visible && Theme.motionScale > 0) roll.restart()
        _shown = value
    }
    // A roll does not wait in a hidden count: the figure is in place at once.
    onVisibleChanged: if (!visible && roll.running) {
        roll.stop()
        figure.y = 0
        figure.opacity = 1
    }

    Label {
        id: figure
        style: root.style
        color: root.color
        font.features: { "tnum": 1 }
        text: root.value + "s"
    }
    FontMetrics {
        id: metrics
        font: figure.font
    }

    ParallelAnimation {
        id: roll
        YAnimator {
            target: figure
            from: 5
            to: 0
            duration: 180
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0, 0, 0, 1, 1, 1]
        }
        OpacityAnimator {
            target: figure
            from: 0
            to: 1
            duration: 180
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0, 0, 0, 1, 1, 1]
        }
    }
}
