import QtQuick
import Hyperbox.Ui

// One opaque surface that carries a part of the window to another place: a rounded rectangle
// with the look of a Surface at each end (its fill, blur layers, ring and top highlight) that
// moves from `from` to `to` on one spring, while the outgoing content fades out and the incoming
// content fades in inside it, so the surface is never empty. At t = 1 it draws exactly what a
// Surface draws at `to`, and at t = 0 the outgoing content as it was: the real items take its
// place with no seam. One ShaderEffect, whose quad holds both ends and their shadows on whole
// device pixels; one animator on t, and the shader follows the spring.
//
//     SendShell {
//         from: slot; to: pill
//         fromRadius: Theme.radiusXl; toRadius: Theme.radiusXl
//         fromColor: Theme.surfaceRaised; toColor: Theme.surfaceRaised
//         fromLevel: Theme.shadow.popover; toLevel: Theme.shadow.popover
//         outgoing: slotStill; outgoingSize: Qt.size(slot.width, slot.height); outgoingWindow: Qt.point(0, 0.25)
//         incoming: pillLayer; incomingSize: Qt.size(pill.width, pill.height)
//         incomingPlace: "center"; incomingWindow: Qt.point(0.18, 0.45)
//         onFinished: …
//     }
ShaderEffect {
    id: root

    // The two ends, in the parent's coordinates.
    property rect from
    property rect to
    property real fromRadius: Theme.radiusLg
    property real toRadius: Theme.radiusLg
    property color fromColor: Theme.surfaceCard
    property color toColor: Theme.surfaceCard
    // Theme.shadow.card or Theme.shadow.popover at each end; null for a flat surface.
    property QtObject fromLevel: Theme.shadow.card
    property QtObject toLevel: Theme.shadow.card
    // A Theme.spring entry: the motion lasts its duration and follows its response.
    property QtObject spring: Theme.spring.shell
    // Each content is a texture provider (a ShaderEffectSource, whose texture holds its size times
    // the window's device pixel ratio, rounded), its size in px, its place in the surface and the
    // part of t it fades over. Places: scaleWidth (at the top left, scaled with the surface's
    // width), center or topLeft (both at its own size).
    property Item outgoing: null
    property size outgoingSize
    property string outgoingPlace: "scaleWidth"
    property point outgoingWindow: Qt.point(0, 0.25)
    property Item incoming: null
    property size incomingSize
    property string incomingPlace: "topLeft"
    property point incomingWindow: Qt.point(0.18, 0.5)
    // The motion's time, 0 to 1; it runs linear, and the surface's way follows the spring.
    property real t: 0
    readonly property bool running: run.running
    // The last motion has ended (and said so once), and when it started (Date.now()).
    property bool ended: true
    property real startedAt: 0

    // The end came: the motion ran out, or finish() or a hide cut it short.
    signal finished()

    function start() {
        run.stop()
        ended = false
        run.duration = spring.duration * Theme.motionScale
        if (run.duration <= 0) {
            end()
            return
        }
        t = 0
        startedAt = Date.now()
        run.start()
    }
    // Where the surface is now, for a motion that takes over from it (the GUI thread never sees
    // the animator's t until its end).
    function rectNow() {
        const x = run.running ? Math.min(1, (Date.now() - startedAt) / run.duration) : t
        const p = wayAt(x)
        return Qt.rect(from.x + (to.x - from.x) * p, from.y + (to.y - from.y) * p,
                       from.width + (to.width - from.width) * p, from.height + (to.height - from.height) * p)
    }
    // The spring's way at time x (0 to 1), as the shader computes it.
    function wayAt(x) {
        if (x >= 1) return 1
        const w = omega * Math.max(x, 0)
        if (zeta >= 0.9999) return 1 - Math.exp(-w) * (1 + w)
        const damped = Math.sqrt(1 - zeta * zeta)
        return 1 - Math.exp(-zeta * w) * (Math.cos(damped * w) + zeta / damped * Math.sin(damped * w))
    }
    // The end now. A hidden shell has nothing to show, and in a hidden window, which does not
    // draw, its animator would wait.
    function finish() {
        if (!run.running) return
        run.stop()
        end()
    }
    onVisibleChanged: if (!visible) finish()
    Connections {
        target: root.Window.window
        enabled: run.running
        function onVisibleChanged() { if (!root.Window.window.visible) root.finish() }
    }
    // Once per motion: stopping an animator reports its end too.
    function end() {
        if (ended) return
        ended = true
        t = 1
        finished()
    }

    readonly property real dpr: Window.window?.devicePixelRatio ?? 1
    // How far each end's ring and blur layers reach past it (as BoxShadow).
    readonly property real reach: Math.max(reachOf(fromLevel), reachOf(toLevel))
    function reachOf(level) {
        if (!level) return 0
        let most = 0
        for (const layer of level.layers)
            most = Math.max(most, 1.5 * layer.blur + layer.spread + Math.max(Math.abs(layer.x), Math.abs(layer.y)))
        for (const ring of level.rings)
            most = Math.max(most, ring.width)
        return Math.ceil(most)
    }
    // The farthest point of the way: a spring with a damping under 1 passes its end once.
    readonly property real peak: zeta < 1 ? 1 + Math.exp(-Math.PI * zeta / Math.sqrt(1 - zeta * zeta)) : 1
    // Both ends, the farthest point and their reach, on whole device pixels of the window, for
    // the whole motion.
    readonly property rect quad: {
        const origin = parent ? parent.mapToItem(null, 0, 0) : Qt.point(0, 0)
        const snap = (v, base, round) => round((base + v) * dpr) / dpr - base
        const far = (a, b) => a + (b - a) * peak
        const ends = (a, b) => [a, b, far(a, b)]
        const left = snap(Math.min(...ends(from.x, to.x)) - reach, origin.x, Math.floor)
        const top = snap(Math.min(...ends(from.y, to.y)) - reach, origin.y, Math.floor)
        const right = snap(Math.max(...ends(from.x + from.width, to.x + to.width)) + reach, origin.x, Math.ceil)
        const bottom = snap(Math.max(...ends(from.y + from.height, to.y + to.height)) + reach, origin.y, Math.ceil)
        return Qt.rect(left, top, right - left, bottom - top)
    }
    x: quad.x
    y: quad.y
    width: quad.width
    height: quad.height

    // Shader uniforms.
    readonly property size size: Qt.size(width, height)
    readonly property rect fromBox: Qt.rect(from.x - quad.x, from.y - quad.y, from.width, from.height)
    readonly property rect toBox: Qt.rect(to.x - quad.x, to.y - quad.y, to.width, to.height)
    readonly property real omega: 2 * Math.PI / spring.response * spring.duration / 1000
    readonly property real zeta: spring.damping
    readonly property vector4d fromShadow1: layerOf(fromLevel, 0)
    readonly property color fromShadow1Color: layerColor(fromLevel, 0)
    readonly property vector4d fromShadow2: layerOf(fromLevel, 1)
    readonly property color fromShadow2Color: layerColor(fromLevel, 1)
    readonly property vector4d toShadow1: layerOf(toLevel, 0)
    readonly property color toShadow1Color: layerColor(toLevel, 0)
    readonly property vector4d toShadow2: layerOf(toLevel, 1)
    readonly property color toShadow2Color: layerColor(toLevel, 1)
    readonly property color fromRing: fromLevel?.rings[0]?.color ?? "transparent"
    readonly property real fromRingWidth: fromLevel?.rings[0]?.width ?? 0
    readonly property color toRing: toLevel?.rings[0]?.color ?? "transparent"
    readonly property real toRingWidth: toLevel?.rings[0]?.width ?? 0
    readonly property color fromHighlight: fromLevel?.highlight ?? "transparent"
    readonly property color toHighlight: toLevel?.highlight ?? "transparent"
    readonly property vector4d outgoingBox: Qt.vector4d(placeOf(outgoingPlace), 0, outgoing ? outgoingSize.width : 0, outgoingSize.height)
    readonly property vector4d incomingBox: Qt.vector4d(placeOf(incomingPlace), 0, incoming ? incomingSize.width : 0, incomingSize.height)
    // A layer the level does not have is clear: CSS pads the shorter shadow list so.
    function layerOf(level, i) {
        const layer = level?.layers[i]
        return layer ? Qt.vector4d(layer.x, layer.y, layer.blur, layer.spread) : Qt.vector4d(0, 0, 0, 0)
    }
    function layerColor(level, i) { return level?.layers[i]?.color ?? "transparent" }
    function placeOf(place) { return ["scaleWidth", "center", "topLeft"].indexOf(place) }

    // Resolved here, from this file: an item of the module resolves a relative shader URL against
    // the built resources, which have no new shader until the crate builds.
    fragmentShader: Qt.resolvedUrl("../foundation/shaders/sendshell.frag.qsb")

    UniformAnimator {
        id: run
        target: root
        uniform: "t"
        from: 0
        to: 1
        onFinished: root.end()
    }
}
