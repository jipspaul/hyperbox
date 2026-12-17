import QtQuick
import QtQuick.Templates as T
import Hyperbox.Ui

// The send pill in motion (artboards SendStates): it says in place what happens to a send, says
// Sent with its drawn check, not sent or queued, comes in and leaves. One moves the main window's
// pill (SendStage.pills); each compose window has its own (`windowMode`), whose Sent and queued
// pills end that window's send. The flow writes what a pill says (`pillContent`, `retextSlot`),
// and SendStage picks the step.
// A new sentence goes through one shell (SendShell) over the pill: the pill keeps its center and
// height while its width moves on the quick spring, the old words fade out over d - 100 … d and
// the new ones in over d - 80 … d + 80 (d: the quick spring at 90 %). The pill's own surface and
// words wait under the shell and show again in the frame it lands. A closed pill comes in with
// its words instead. At reduced motion every step is a 200 ms cross-fade.
Item {
    id: root

    // The flow (ComposeFlow) whose pills these are.
    property var flow
    // A compose window's pill: it ends its own steps when its window changes size, ratio or
    // visibility, and its Sent and queued pills end with the window's send (finishSent).
    property bool windowMode: false
    // A step runs, or a pill leaves: a capture waits.
    readonly property bool busy: current !== null
    // A step that SendStage started is over, at its end or cut short; `step` names its function.
    signal landed(string key, string step)

    // How long a pill stays after its sentence: Sent (in a compose window, then the window goes)
    // and queued. Hover and focus hold the time, as a toast's.
    readonly property int sentLife: windowMode ? 1200 : 2400
    readonly property int queuedLife: 4000

    // Over the toasts of its window: a compose window's own, else the flow's. A part that a
    // property holds has no parent of its own to find a window by.
    readonly property Item overlay: windowMode ? T.Overlay.overlay : flow ? flow.T.Overlay.overlay : null
    onOverlayChanged: if (overlay) parent = overlay
    Component.onCompleted: if (overlay) parent = overlay
    anchors.fill: parent
    enabled: false
    z: 1
    // Only while its shell or its cross-fade draws over the pill: a visible child of the overlay
    // under the pointer keeps the swipes and Ctrl+wheel from the items under it, as an open popup
    // does. A pill that comes in or leaves moves its own card.
    visible: busy && drawing
    property bool drawing: false

    // The step that runs, or null: { key, outbox, name, target, record, slot, toast, content,
    // phase, since, span, from, fromSize, shelled, external }. phase: grab (the old words are
    // being taken), move, out (the pill leaves), done (it lands in the next turn). `since`: the new
    // words showed, and `span`: the time of the motion that brings them. `shelled`: the new words
    // come through the shell, else through the fade.
    property var current: null
    // The pill's time after its sentence: { record, slot, toast }, the ms it has left and since
    // when it runs. Kept on this item (QTBUG-152364).
    property var held: null
    property real heldLeft: 0
    property real heldSince: 0
    // Counts the steps that took the contents: a source lets go only when no later step took it.
    property int taken: 0
    // Work that waits for the next frame on screen.
    property var afterFrame: []
    // The part itself calls the flow, which changes the slot: that is no other toast.
    property bool acting: false
    // The step whose motion runs: an animator that was stopped can still report its end, late.
    property var moving: null
    // The toast whose rim this part lit: the light goes when that toast closes, whoever closes it.
    property var litToast: null

    readonly property real dpr: Window.window?.devicePixelRatio ?? 1
    readonly property bool motion: Theme.motionScale > 0
    // d, before motionScale.
    readonly property real d: Motion.springAt("quick", 0.9)
    // The pill's card in this part's coordinates, as it is now: its popup item sits in the
    // overlay that this part fills.
    readonly property rect pill: {
        const card = current?.toast.contentItem ?? null
        const item = card?.parent ?? null
        return item ? Qt.rect(item.x + card.x, item.y + card.y, card.width, card.height) : Qt.rect(0, 0, 0, 0)
    }
    readonly property size layerSize: {
        const layer = current?.toast.contentLayer ?? null
        return layer ? Qt.size(layer.width, layer.height) : Qt.size(0, 0)
    }

    // The countdown pill comes in, opacity and 8 px up on the snappy spring: a compose window's,
    // or the main window's when the composer is no longer on screen to fold into it.
    function enter(record, toast) {
        const s = begin(record, toast, "enter", "pending")
        call(() => flow.showPill(record, true))
        // An error that shows keeps the slot: the pill waits behind it (ComposeFlow.showToast).
        if (!shows(s)) return landSoon(s)
        comeIn(s)
    }
    // The pill says `target` (sending, queued or failed). The same words start only the light
    // (Undo send off: the pill already says Sending when the send leaves).
    function retext(record, toast, target) { say(record, toast, "retext", target) }
    // Sent: the seal plays while "Sent “x”" comes with View and its check; the pill stays
    // `sentLife`, then leaves where it is (in a compose window, the window's send ends).
    function sentPill(record, toast) { say(record, toast, "sentPill", "delivered") }
    // Not sent: the error tone, the provider's refusal and the failed rim.
    function failPill(record, toast) { say(record, toast, "failPill", "failed") }
    // Queued: the clock, Undo and a dim light, for `queuedLife`.
    function queuedPill(record, toast) { say(record, toast, "queuedPill", "queued") }
    // The pill leaves where it is: 160 ms out; a send taken back fades in 200 ms (`removed`).
    function leave(record, toast, removed) {
        const s = begin(record, toast, "leave", removed ? "removed" : "gone")
        if (!shows(s)) return landSoon(s)
        goOut(s, removed)
    }
    // The pill as `target` leaves it, at once: no motion and no `landed`.
    function jump(record, toast, target) {
        finish()
        stopHold()
        const slot = record.slot
        const showsIt = toast.visible && slot.toastOutbox === record.outbox
        if (target === "pending") {
            call(() => flow.showPill(record, true))
            if (toast.visible && slot.toastOutbox === record.outbox) setEdge(toast, "")
        } else if (["sending", "queued", "failed", "delivered"].includes(target)) {
            const content = flow.pillContent(record, target)
            if (!(showsIt && same(toast, content))) call(() => flow.retextSlot(slot, record, content))
            settle({ record, slot, toast, target, since: Date.now() })
        } else if (showsIt) {
            call(() => toast.quietClose())
        }
        rest(toast.contentItem)
    }
    // Every step that runs, at its end now: what it was going to show shows, and it lands.
    function finish() {
        const s = current
        if (!s) return
        const phase = s.phase
        s.phase = "done"
        stop(s)
        if (phase === "grab" && shows(s)) {
            // The old words were never taken: the new ones show at once.
            call(() => flow.retextSlot(s.slot, s.record, s.content))
            s.since = Date.now()
        }
        if (phase === "out" && shows(s)) {
            call(() => s.toast.quietClose())
        } else if (phase !== "out" && phase !== "done" && shows(s)) {
            if (s.target === "delivered") s.toast.glyph.finish()
            settle(s)
        }
        rest(s.toast.contentItem)
        end(s)
    }

    function begin(record, toast, name, target) {
        finish()
        // A step that the landing started at once is over too: this one takes the pill.
        finish()
        stopHold()
        const s = { key: record.key, outbox: record.outbox, name, target, record, slot: record.slot, toast,
                    content: null, phase: "move", since: Date.now(), span: 0, from: Qt.rect(0, 0, 0, 0),
                    fromSize: Qt.size(0, 0), shelled: motion, external: true }
        current = s
        return s
    }
    function say(record, toast, name, target) {
        const s = begin(record, toast, name, target)
        s.content = flow.pillContent(record, target)
        // Another send or another toast holds the slot: SendStage shows this one when it closes.
        if (toast.visible && !shows(s)) return landSoon(s)
        if (!toast.visible) {
            call(() => flow.retextSlot(s.slot, record, s.content))
            return comeIn(s)
        }
        if (same(toast, s.content)) {
            settle(s)
            return landSoon(s)
        }
        grab(s)
    }
    function shows(s) { return !!s && s.toast.visible && s.slot.toastOutbox === s.outbox }
    function same(toast, content) {
        return toast.message === content.message && toast.icon === content.icon && toast.action === content.action
            && toast.tone === content.tone && !toast.counting
    }
    function call(fn) {
        acting = true
        try {
            fn()
        } finally {
            acting = false
        }
    }

    // The old words, as they are: the frame that takes them draws them through the shell, which
    // covers the pill from this frame on (or, at reduced motion, over the pill's own hidden words).
    function grab(s) {
        s.phase = "grab"
        drawing = true
        const layer = s.toast.contentLayer
        s.from = pill
        s.fromSize = Qt.size(layer.width, layer.height)
        taken++
        before.sourceItem = layer
        before.sourceRect = Qt.rect(0, 0, layer.width, layer.height)
        before.width = layer.width
        before.height = layer.height
        before.textureSize = Qt.size(Math.round(layer.width * dpr), Math.round(layer.height * dpr))
        before.opacity = 1
        if (s.shelled) {
            const span = Theme.spring.quick.duration
            shell.from = s.from
            shell.to = s.from
            shell.outgoing = before
            shell.outgoingSize = s.fromSize
            shell.outgoingWindow = Qt.point((d - 100) / span, d / span)
            // A texture to sample until the new words come; it shows nothing at size 0.
            shell.incoming = before
            shell.incomingSize = Qt.size(0, 0)
            shell.t = 0
            shell.visible = true
            s.toast.surfaceShown = false
        } else {
            after.sourceItem = layer
            after.hideSource = true
            after.opacity = 0
            words.visible = true
        }
        before.scheduleUpdate()
    }
    // The old words are taken: the pill takes its new ones, under the shell or the fade.
    function swap() {
        const s = current
        if (!s || s.phase !== "grab") return
        if (!shows(s)) return cut(s)
        const layer = s.toast.contentLayer
        call(() => flow.retextSlot(s.slot, s.record, s.content))
        setEdge(s.toast, "")
        after.sourceItem = layer
        after.hideSource = true
        s.phase = "move"
        s.since = Date.now()
        s.span = s.shelled ? Theme.spring.quick.duration * Theme.motionScale : 200
        if (s.shelled) {
            const span = Theme.spring.quick.duration
            shell.to = Qt.binding(() => root.pill)
            shell.incoming = after
            shell.incomingSize = Qt.binding(() => root.layerSize)
            shell.incomingWindow = Qt.point((d - 80) / span, (d + 80) / span)
            if (s.target === "delivered") seal(s)
            moving = s
            shell.start()
        } else {
            moving = s
            crossfade.start()
        }
        if (s.target === "delivered") check(s.toast)
    }
    // The seal follows the shell's way: two clear shells on its spring carry the ring over it and
    // the halo under it (a shell draws its blur layers inside a clear surface too).
    function seal(s) {
        for (const look of [sealRing, sealHalo]) {
            look.from = s.from
            look.to = Qt.binding(() => root.pill)
            look.opacity = 0
            look.visible = true
            look.start()
        }
        sealing.start()
    }
    // The Sent check draws from d - 80 and pops on the bouncy spring from d - 40.
    function check(toast) {
        toast.glyph.draw((d - 80) * Theme.motionScale)
        toast.glyph.pop((d - 40) * Theme.motionScale)
    }
    // A closed pill comes in with its words: opacity and 8 px up on the snappy spring.
    function comeIn(s) {
        s.phase = "move"
        s.since = Date.now()
        const card = s.toast.contentItem
        const spring = Theme.spring.snappy
        arrivalFade.target = card
        arrivalRise.target = card
        arrivalFade.duration = arrivalRise.duration = motion ? spring.duration * Theme.motionScale : 200
        s.span = arrivalFade.duration
        arrivalFade.easing.bezierCurve = arrivalRise.easing.bezierCurve = motion ? spring.curve : Theme.easing.linear
        arrivalRise.from = motion ? 8 : 0
        card.opacity = 0
        card.y = arrivalRise.from
        if (s.target === "delivered") check(s.toast)
        moving = s
        arrival.start()
    }
    // The pill leaves where it is: opacity and 4 px down over 160 ms, or a 200 ms fade.
    function goOut(s, removed) {
        s.phase = "out"
        const card = s.toast.contentItem
        const fade = motion && !removed
        departureFade.target = card
        departureDrop.target = card
        departureFade.duration = departureDrop.duration = fade ? 160 : 200
        departureFade.easing.bezierCurve = departureDrop.easing.bezierCurve = fade ? [0.3, 0, 1, 1, 1, 1] : Theme.easing.linear
        departureDrop.to = fade ? 4 : 0
        moving = s
        departure.start()
    }

    // The motion ran out: the real pill takes over in this frame.
    function land() {
        const s = current
        if (!s || s.phase !== "move" || moving !== s) return
        moving = null
        s.phase = "done"
        reveal(s)
        settle(s)
        end(s)
    }
    function gone() {
        const s = current
        if (!s || s.phase !== "out" || moving !== s) return
        moving = null
        s.phase = "done"
        current = null
        if (shows(s)) call(() => s.toast.quietClose())
        rest(s.toast.contentItem)
        releaseSources()
        if (s.external) landed(s.key, s.name)
    }
    // Another toast took the slot, or the pill closed, during the step: the toast is its own again.
    function cut(s) {
        if (!s) return
        s.phase = "done"
        stop(s)
        rest(s.toast.contentItem)
        if (s.target === "delivered") s.toast.glyph.finish()
        end(s)
    }
    function stop(s) {
        moving = null
        for (const animation of [crossfade, arrival, departure])
            animation.stop()
        reveal(s)
    }
    // The pill's own surface and words show; nothing of the step's covers them.
    function reveal(s) {
        sealing.stop()
        s.toast.surfaceShown = true
        after.hideSource = false
        for (const look of [shell, sealRing, sealHalo])
            look.visible = false
        words.visible = false
        drawing = false
    }
    function rest(card) {
        card.opacity = 1
        card.y = 0
    }
    function end(s) {
        if (current !== s) return
        current = null
        releaseSources()
        if (s.external) landed(s.key, s.name)
    }
    function landSoon(s) {
        s.phase = "done"
        Qt.callLater(() => end(s))
    }
    // The textures let go of the pill once a frame without them is on screen (a layer that goes
    // inside a resize crashes Qt, AttachmentTile).
    function releaseSources() {
        const at = taken
        afterFrame = afterFrame.concat([() => {
            if (root.taken !== at) return
            before.sourceItem = null
            after.sourceItem = null
        }])
    }

    // After a sentence: the rim's light for it, and how long the pill stays: its life from the
    // sentence, of which the motion that brought it counts its own time at most. A motion that
    // ended late (a frame that took long) takes nothing from the time the pill shows.
    function settle(s) {
        setEdge(s.toast, { sending: "sending", queued: "queued", failed: "failed" }[s.target] ?? "")
        const life = s.target === "delivered" ? sentLife : s.target === "queued" ? queuedLife : 0
        if (life > 0) hold(s, life - Math.min(Date.now() - s.since, s.span ?? 0))
    }
    function setEdge(toast, mode) {
        toast.edge = mode
        litToast = mode !== "" ? toast : null
    }
    function hold(s, ms) {
        held = { record: s.record, slot: s.slot, toast: s.toast }
        heldLeft = Math.max(0, ms)
        runHold()
    }
    function runHold() {
        if (!held || held.toast.paused) return
        heldSince = Date.now()
        holdTimer.interval = Math.max(1, heldLeft)
        holdTimer.restart()
    }
    function pauseHold() {
        if (!holdTimer.running) return
        holdTimer.stop()
        heldLeft = Math.max(0, heldLeft - (Date.now() - heldSince))
    }
    function stopHold() {
        held = null
        holdTimer.stop()
    }
    // The pill's time is up: it leaves where it is, or a compose window's send ends.
    function holdOver() {
        const h = held
        held = null
        if (!h || current || !h.toast.visible || h.slot.toastOutbox !== h.record.outbox) return
        if (windowMode) {
            call(() => flow.finishSent(h.slot))
            return
        }
        const s = { key: h.record.key, outbox: h.record.outbox, name: "leave", target: "gone", record: h.record,
                    slot: h.slot, toast: h.toast, content: null, phase: "move", since: Date.now(),
                    from: Qt.rect(0, 0, 0, 0), fromSize: Qt.size(0, 0), shelled: motion, external: false }
        current = s
        goOut(s, false)
    }

    Timer {
        id: holdTimer
        onTriggered: root.holdOver()
    }
    Connections {
        target: root.held?.toast ?? null
        function onPausedChanged() {
            if (root.held?.toast.paused) root.pauseHold()
            else root.runHold()
        }
        function onVisibleChanged() { if (root.held && !root.held.toast.visible) root.stopHold() }
    }
    Connections {
        target: root.litToast
        // A pill that its slot showed again as the toast closed (one that another toast covered)
        // keeps the light it took then.
        function onClosed() {
            const toast = root.litToast
            if (toast.visible) return
            root.litToast = null
            toast.edge = ""
        }
    }
    Connections {
        target: root.held?.slot ?? null
        function onToastOutboxChanged() {
            if (!root.acting && root.held && root.held.slot.toastOutbox !== root.held.record.outbox) root.stopHold()
        }
    }
    // Another toast takes the slot, or the pill closes or moves, while a step runs.
    Connections {
        target: root.current?.slot ?? null
        function onToastOutboxChanged() { if (!root.acting && !root.shows(root.current)) root.cut(root.current) }
    }
    Connections {
        target: root.current?.toast ?? null
        function onVisibleChanged() { if (!root.acting && root.current && !root.current.toast.visible) root.cut(root.current) }
        function onParentChanged() { if (!root.acting) root.finish() }
    }
    Connections {
        target: root.windowMode ? root.Window.window : null
        function onWidthChanged() { root.finish() }
        function onHeightChanged() { root.finish() }
        function onDevicePixelRatioChanged() { root.finish() }
        function onVisibleChanged() { root.finish() }
    }
    Connections {
        target: root.afterFrame.length ? root.Window.window : null
        function onFrameSwapped() {
            const work = root.afterFrame
            root.afterFrame = []
            for (const fn of work)
                Qt.callLater(fn)
        }
    }
    Connections {
        target: before
        function onScheduledUpdateCompleted() { root.swap() }
    }

    // The seal's look on the shell's way: SendEdge's 1 px ring and its halo (blur 8, spread 0 to 4).
    Item {
        id: ringLook
        visible: false
        readonly property var layers: []
        readonly property var rings: [{ width: 1, color: Theme.sendSeal }]
        readonly property color highlight: "transparent"
    }
    Item {
        id: haloFrom
        visible: false
        readonly property var layers: [{ x: 0, y: 0, blur: 8, spread: 0, color: Theme.sendHalo }]
        readonly property var rings: []
        readonly property color highlight: "transparent"
    }
    Item {
        id: haloTo
        visible: false
        readonly property var layers: [{ x: 0, y: 0, blur: 8, spread: 4, color: Theme.sendHalo }]
        readonly property var rings: []
        readonly property color highlight: "transparent"
    }

    SendShell {
        id: sealHalo
        visible: false
        spring: Theme.spring.quick
        fromRadius: Theme.radiusXl
        toRadius: Theme.radiusXl
        fromColor: "transparent"
        toColor: "transparent"
        fromLevel: haloFrom
        toLevel: haloTo
        // A texture only to sample: no content shows (its size is 0).
        outgoing: before
        incoming: before
    }
    SendShell {
        id: shell
        visible: false
        spring: Theme.spring.quick
        fromRadius: Theme.radiusXl
        toRadius: Theme.radiusXl
        fromColor: Theme.surfaceRaised
        toColor: Theme.surfaceRaised
        fromLevel: Theme.shadow.popover
        toLevel: Theme.shadow.popover
        outgoingPlace: "topLeft"
        incomingPlace: "topLeft"
        onFinished: root.land()
    }
    SendShell {
        id: sealRing
        visible: false
        spring: Theme.spring.quick
        fromRadius: Theme.radiusXl
        toRadius: Theme.radiusXl
        fromColor: "transparent"
        toColor: "transparent"
        fromLevel: ringLook
        toLevel: ringLook
        outgoing: before
        incoming: before
    }
    // The words of a step at reduced motion, where the pill is: the old ones fade out over the
    // new ones. At full motion they are the shell's two contents.
    Item {
        id: words
        visible: false
        x: root.pill.x
        y: root.pill.y
        width: root.pill.width
        height: root.pill.height
        clip: true

        ShaderEffectSource {
            id: before
            live: false
        }
        ShaderEffectSource {
            id: after
            width: root.layerSize.width
            height: root.layerSize.height
            textureSize: Qt.size(Math.round(width * root.dpr), Math.round(height * root.dpr))
        }
    }

    // The seal: the edge lights over 96 ms, then lets go over 224 ms (SendEdge's).
    ParallelAnimation {
        id: sealing
        SequentialAnimation {
            OpacityAnimator { target: sealRing; from: 0; to: 1; duration: 96 * Theme.motionScale }
            OpacityAnimator {
                target: sealRing
                from: 1
                to: 0
                duration: 224 * Theme.motionScale
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.2, 0, 0, 1, 1, 1]
            }
        }
        SequentialAnimation {
            OpacityAnimator { target: sealHalo; from: 0; to: 1; duration: 96 * Theme.motionScale }
            OpacityAnimator {
                target: sealHalo
                from: 1
                to: 0
                duration: 224 * Theme.motionScale
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.2, 0, 0, 1, 1, 1]
            }
        }
    }
    ParallelAnimation {
        id: crossfade
        OpacityAnimator { target: before; from: 1; to: 0; duration: 200 }
        OpacityAnimator { target: after; from: 0; to: 1; duration: 200 }
        onFinished: root.land()
    }
    ParallelAnimation {
        id: arrival
        OpacityAnimator { id: arrivalFade; from: 0; to: 1; easing.type: Easing.BezierSpline }
        YAnimator { id: arrivalRise; to: 0; easing.type: Easing.BezierSpline }
        onFinished: root.land()
    }
    ParallelAnimation {
        id: departure
        OpacityAnimator { id: departureFade; from: 1; to: 0; easing.type: Easing.BezierSpline }
        YAnimator { id: departureDrop; from: 0; easing.type: Easing.BezierSpline }
        onFinished: root.gone()
    }
}
