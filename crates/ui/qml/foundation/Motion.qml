pragma Singleton
import QtQuick

// Where a render-thread animation (an Animator) is now. Its value on the screen is not readable on
// the GUI thread while it runs, and it is written back only after the next frame, so a motion that
// retargets (docs/adr/0012: "interruption retargets from the value on screen") computes it:
//     const x = Motion.value(from, to, Theme.easing.enter, startedAt, duration)
// It also shapes curves for animators, so that a motion keeps its timing on the render thread: the
// time at which a curve or a spring reaches a share of its way, a part of a curve, and a curve
// that waits.
QtObject {
    // An Easing.BezierSpline curve [c1x, c1y, c2x, c2y, x, y, …] at time t (0..1). As Qt does, the
    // segment is the first one that ends at or after t.
    function ease(curve, t) {
        if (t <= 0) return 0
        if (t >= 1) return 1
        let i = 0, x0 = 0, y0 = 0
        while (i + 6 < curve.length && curve[i + 4] < t) {
            x0 = curve[i + 4]
            y0 = curve[i + 5]
            i += 6
        }
        const s = _param(x0, curve[i], curve[i + 2], curve[i + 4], t)
        return _bezier(y0, curve[i + 1], curve[i + 3], curve[i + 5], s)
    }
    // The value now of a motion from `from` to `to` that started at `startedAt` (Date.now()).
    function value(from, to, curve, startedAt, duration) {
        if (duration <= 0) return to
        return from + (to - from) * ease(curve, (Date.now() - startedAt) / duration)
    }
    // A handover on a motion's progress t (0..1): what goes out is gone at `at`, what comes in
    // starts there, so two parts in one place never show together.
    //     snippet.opacity: Motion.outgoing(openness, 0.35); recipients.opacity: Motion.incoming(openness, 0.35)
    function outgoing(t, at) { return Math.max(0, 1 - t / at) }
    function incoming(t, at) { return Math.max(0, (t - at) / (1 - at)) }

    // The ms (before motionScale, as the spring's duration) at which the spring `name`
    // (Theme.spring) first reaches `share` of its way, from its step response: a delay given as a
    // share of a spring. A share that the spring never reaches gives its duration.
    //     const d = Motion.springAt("quick", 0.9)
    function springAt(name, share) {
        const spring = Theme.spring[name]
        const w = 2 * Math.PI / spring.response, z = spring.damping
        const wd = w * Math.sqrt(1 - z * z)
        const at = t => z < 1 ? 1 - Math.exp(-z * w * t) * (Math.cos(wd * t) + z * w / wd * Math.sin(wd * t))
                              : 1 - Math.exp(-w * t) * (1 + w * t)
        // The response rises to its first peak (at π / wd) before it can come back, and to its
        // end when it does not bounce: the first time it reaches the share is in there.
        const end = spring.duration / 1000
        let lo = 0, hi = z < 1 ? Math.min(Math.PI / wd, end) : end
        if (at(hi) < share) return spring.duration
        for (let i = 0; i < 48; ++i) {
            const t = (lo + hi) / 2
            if (at(t) < share) lo = t
            else hi = t
        }
        return hi * 1000
    }
    // The time t (0..1) at which `curve`, which only rises, first reaches `share` of its way. A
    // share that the curve never reaches gives 1.
    function reach(curve, share) {
        let lo = 0, hi = 1
        for (let i = 0; i < 48; ++i) {
            const t = (lo + hi) / 2
            if (ease(curve, t) < share) lo = t
            else hi = t
        }
        return hi
    }
    // The part of `curve` from time t0 to t1 (0..1), as a curve of its own. An animator that runs
    // it from the motion's value at t0 to its value at t1, for (t1 - t0) of the duration, moves
    // as that part of the whole motion. t0 and t1 are times: in a web animation with one easing,
    // a keyframe's offset is a share of the eased way, so its time is reach(curve, offset).
    //     const peak = Motion.reach(curve, 0.4), hop = Motion.split(curve, 0, peak)
    function split(curve, t0, t1) {
        const y0 = ease(curve, t0), y1 = ease(curve, t1)
        // A part in which the motion does not move needs no curve of its own.
        if (!(t1 > t0) || y1 === y0) return Theme.easing.linear
        const part = []
        let x0 = 0, yStart = 0
        for (let i = 0; i < curve.length; i += 6) {
            const xs = [x0, curve[i], curve[i + 2], curve[i + 4]]
            const ys = [yStart, curve[i + 1], curve[i + 3], curve[i + 5]]
            x0 = xs[3]
            yStart = ys[3]
            if (xs[3] <= t0 || xs[0] >= t1) continue
            const a = xs[0] < t0 ? _param(...xs, t0) : 0
            const b = xs[3] > t1 ? _param(...xs, t1) : 1
            for (const [u, v, w] of [[a, a, b], [a, b, b], [b, b, b]])
                part.push((_blossom(xs, u, v, w) - t0) / (t1 - t0), (_blossom(ys, u, v, w) - y0) / (y1 - y0))
        }
        part[part.length - 2] = 1
        part[part.length - 1] = 1
        return part
    }
    // `curve` after a still start: an animator of `totalMs` with this curve waits `delayMs`, then
    // plays `curve` in the time left, so a delay rides inside one animator. The still start is one
    // more segment, and Qt plays 10 at most (it writes past its lists for more), so `curve` has 9
    // at most, as every Theme.spring curve has.
    function delayed(curve, delayMs, totalMs) {
        if (delayMs <= 0 || totalMs <= 0) return curve
        if (curve.length / 6 >= 10)
            throw new Error("Motion.delayed: a curve of " + curve.length / 6 + " segments has no room for a delay")
        const a = delayMs / totalMs
        const out = [a / 3, 0, 2 * a / 3, 0, a, 0]
        for (let i = 0; i < curve.length; i += 2)
            out.push(a + curve[i] * (1 - a), curve[i + 1])
        out[out.length - 2] = 1
        return out
    }

    function _bezier(p0, p1, p2, p3, s) {
        const u = 1 - s
        return u * u * u * p0 + 3 * u * u * s * p1 + 3 * u * s * s * p2 + s * s * s * p3
    }
    // The parameter s at which a segment's x, which only rises, reaches x.
    function _param(x0, x1, x2, x3, x) {
        let lo = 0, hi = 1
        for (let i = 0; i < 48; ++i) {
            const s = (lo + hi) / 2
            if (_bezier(x0, x1, x2, x3, s) < x) lo = s
            else hi = s
        }
        return (lo + hi) / 2
    }
    // The blossom of the cubic with points p: (a, a, a) is its point at a, and (a, a, b), (a, b, b)
    // and (b, b, b) are the control points and the end of its part from a to b.
    function _blossom(p, u, v, w) {
        const lerp = (from, to, t) => from + (to - from) * t
        const q = [lerp(p[0], p[1], u), lerp(p[1], p[2], u), lerp(p[2], p[3], u)]
        return lerp(lerp(q[0], q[1], v), lerp(q[1], q[2], v), w)
    }
}
