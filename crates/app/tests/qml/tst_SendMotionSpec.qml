// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtCore
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. The stage's motions as v13 times them, read from the objects
// that play them: the fold's shell on the shell spring with the box out by 0.25 and the pill in
// over 0.18 to 0.45 (a live layer of the pill, which lays out as it opens), the answered card's
// page glide on the smooth spring, the unfold's pill out by 0.2 and box in over 0.35 to 0.8, the
// sheet's scrim on the smooth spring, the waits of the press (270 ms), of Undo (350 ms) and of the
// row's fade (120 ms). At reduced motion every step is a 200 ms linear crossfade and no shell is
// made to show; the sheet's stills draw over the stage's scrim. Its references are half and twice its time: a frame of the test's software
// renderer can take longer than a tenth of 200 ms.
Item {
    id: test
    readonly property bool busy: driver.busy
    // The host's own limit: the steps wait for several sends.
    readonly property int timeout: 40000

    readonly property var compose: shell.compose
    readonly property var stage: compose.stage
    readonly property var sends: compose.sends
    readonly property var reply: compose.replyEditor
    readonly property var sheet: compose.sheet
    readonly property var toast: compose.toast
    readonly property string subject: "Flight change for Friday"
    property Item sendShell: null
    property var fadeIn: null
    property var clampGlide: null
    property int shells: 0
    // At the landing the late reference still ran; the early one has ended by the next step.
    property bool lateRan: false

    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }
    TestEvent { id: events }
    function key_(k, modifiers) { events.keyClick(k, modifiers ?? Qt.NoModifier, -1) }
    function type(text) { for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1) }
    function named(item, name) {
        for (const c of item.children) {
            if (c.objectName === name) return c
            const found = named(c, name)
            if (found) return found
        }
        return null
    }
    function part(name) {
        for (const o of stage.data)
            if (o.objectName === name) return o
        return null
    }
    function same(a, b) { return a.length === b.length && a.every((v, i) => Math.abs(v - b[i]) < 1e-9) }
    // `a` draws under `b`, two children of one item.
    function under(a, b) {
        const kids = Array.from(a.parent.children)
        return a.parent === b.parent && (a.z < b.z || (a.z === b.z && kids.indexOf(a) < kids.indexOf(b)))
    }
    function point(p, x, y) { return Math.abs(p.x - x) < 1e-9 && Math.abs(p.y - y) < 1e-9 }
    function threadOpen() { return shell.thread?.subject === test.subject && compose.message >= 0 }
    function pending() {
        const r = sends.records[0]
        return !!r && (test.stage.plays[String(r.key)]?.shown || r.shown) === "pending" && test.stage.idle
    }
    function boxBack() { return test.stage.idle && compose.replying && test.sends.records.length === 0 }

    // The reduced crossfades' references, started in the GUI step they start.
    Item {
        id: marker
        OpacityAnimator { id: early; target: marker; from: 1; to: 0.5; duration: 100 }
        OpacityAnimator { id: late; target: marker; from: 1; to: 0.5; duration: 400 }
    }
    Connections {
        target: test.fadeIn
        function onStarted() {
            test.lateRan = false
            early.restart()
            late.restart()
        }
        function onFinished() { test.lateRan = late.running }
    }
    Connections {
        target: test.sendShell
        function onVisibleChanged() { if (test.sendShell.visible) test.shells++ }
    }
    Connections {
        target: shell.readerPane
        function onClampGlideChanged() { if (shell.readerPane.clampGlide) test.clampGlide = shell.readerPane.clampGlide }
    }

    Settings { id: composeFile; location: AppInfo.settingsFile; category: "compose" }
    Item {
        width: 1280
        height: 800
        AppShell { id: shell; anchors.fill: parent }
    }
    Component.onCompleted: Theme.motionScale = 1

    StepDriver {
        id: driver
        timeout: 8000
        steps: [
            { what: "the demo thread opens", until: () => test.threadOpen() && test.stage !== null, then: () => {
                composeFile.setValue("undoSend", 5)
                test.sendShell = test.named(test.stage, "sendShell")
                test.fadeIn = test.part("sendFadeIn")
                test.key_(Qt.Key_R)
            } },
            { what: "the reply box", until: () => compose.replying && reply.editor.activeFocus, then: () => {
                test.type("Timed reply.")
                test.key_(Qt.Key_Return, Qt.ControlModifier)
            } },
            { what: "the fold", until: () => test.stage.carried?.went === true && test.sendShell.running, layout: false, then: () => {
                const s = test.sendShell
                test.check(s.spring === Theme.spring.shell && s.running, "the shell runs on the shell spring")
                test.check(s.fromRadius === 16 && s.toRadius === 16 && s.fromLevel === Theme.shadow.popover && s.toLevel === Theme.shadow.popover
                           && Qt.colorEqual(s.fromColor, Theme.surfaceRaised), "raised, with the popover's shadow and 16 px corners")
                test.check(s.outgoingPlace === "scaleWidth" && test.point(s.outgoingWindow, 0, 0.25), "the box scales with the shell, out by 0.25")
                test.check(s.incomingPlace === "center" && test.point(s.incomingWindow, 0.18, 0.45), "the pill in, centered, over 0.18 to 0.45")
                const still = test.named(test.stage, "sendStillA")
                test.check(!still.live && still.mipmap, "the box is a still, with mipmaps for its scale")
                const layer = test.named(test.stage, "sendLayerB")
                test.check(layer.sourceItem === test.toast.contentLayer && layer.hideSource && layer.textureSize.width === 0,
                           "the pill shows only through the shell, in a layer that follows its size as it lays out")
                test.check(test.clampGlide && test.clampGlide.duration === Theme.spring.smooth.duration
                           && test.same(test.clampGlide.curve, Theme.spring.smooth.curve), "the page's end glides on the smooth spring")
            } },
            { what: "the pill counts down", until: () => test.pending(), then: () => test.key_(Qt.Key_Z) },
            { what: "the unfold", until: () => test.stage.carried?.went === true, layout: false, then: () => {
                const s = test.sendShell
                test.check(s.outgoingPlace === "center" && test.point(s.outgoingWindow, 0, 0.2), "the pill out by 0.2")
                test.check(s.incomingPlace === "scaleWidth" && test.point(s.incomingWindow, 0.35, 0.8), "the box in over 0.35 to 0.8")
                test.check(!test.named(test.stage, "sendStillB").mipmap, "the pill's still at its own size")
                test.check(test.named(test.stage, "sendLayerA").hideSource, "the box shows only through the shell")
            } },
            { what: "the box is back", until: () => test.boxBack(), then: () => {
                Theme.motionScale = 0
                test.shells = 0
                test.key_(Qt.Key_Return, Qt.ControlModifier)
            } },
            { what: "the reduced fold", until: () => test.stage.carried?.went === true, layout: false, then: () => {
                const out = test.part("sendFadeOut"), into = test.part("sendFadeIn")
                test.check(out.target === test.named(test.stage, "sendStillA") && into.target === test.toast.contentItem,
                           "the box's still fades out, the pill fades in")
                test.check(out.duration === 200 && into.duration === 200 && test.same(into.easing.bezierCurve, Theme.easing.linear),
                           "200 ms, linear")
            } },
            { what: "it lands with the crossfade", until: () => test.pending(), then: () => {
                test.check(!early.running && test.lateRan, "the crossfade lands between 100 and 400 ms")
                test.key_(Qt.Key_Z)
            } },
            { what: "the reduced unfold", until: () => test.stage.carried?.went === true && !test.stage.carried.waits, layout: false, then: () => {
                const into = test.part("sendFadeIn")
                test.check(into.target === test.named(test.stage, "sendLayerA"), "the box fades in")
            } },
            { what: "the box is back with no shell", until: () => test.boxBack(), then: () => {
                test.check(!early.running && test.lateRan, "the unfold's crossfade lands between 100 and 400 ms")
                test.check(test.shells === 0, "no shell shows at reduced motion")
                reply.discardClicked()
                compose.newMessageTo("lina@example.com")
            } },
            { what: "a sheet at reduced motion", until: () => sheet.opened, then: () => {
                sheet.subject = "Timed sheet"
                sheet.bodyEditor.forceActiveFocus()
                test.type("Sheet.")
                test.key_(Qt.Key_Return, Qt.ControlModifier)
            } },
            { what: "its scrim fades linear", until: () => test.stage.carried?.went === true, layout: false, then: () => {
                const fade = test.part("sendScrimFade")
                test.check(fade.duration === 200 && test.same(fade.easing.bezierCurve, Theme.easing.linear), "200 ms, linear")
                const scrim = test.named(test.stage, "sendScrim")
                test.check(["sendStillA", "sendStillB", "sendLayerA", "sendLayerB"].every(n => test.under(scrim, test.named(test.stage, n))),
                           "the crossfade's stills show the form over the scrim, undimmed")
            } },
            { what: "the sheet's pill", until: () => test.pending(), then: () => {
                Theme.motionScale = 1
                test.key_(Qt.Key_Z)
            } },
            { what: "the sheet unfolds", until: () => test.stage.carried?.went === true, layout: false, then: () => {
                const fade = test.part("sendScrimFade")
                test.check(fade.duration === Theme.spring.smooth.duration && test.same(fade.easing.bezierCurve, Theme.spring.smooth.curve),
                           "the scrim on the smooth spring")
            } },
            { what: "the sheet is back", until: () => test.stage.idle && sheet.opened && test.sends.records.length === 0,
              then: () => sheet.discardClicked() },
            { what: "the toast closes", until: () => !sheet.visible, then: () => test.toast.close() },
            { what: "closed", until: () => !test.toast.visible },
        ]
    }
}
