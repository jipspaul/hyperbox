import QtQuick
import Hyperbox.Ui

// Run by crates/app/tests/qml.rs. The springs (Theme.spring) as Qt plays them, and Motion's curve
// helpers: springAt, reach, split and delayed. Each failed check prints an error, which fails the
// test.
Item {
    function check(ok, what) {
        if (!ok) console.error("FAIL: " + what)
    }

    // Qt's own reading of a curve: the easing of an animation, which an animator also uses.
    NumberAnimation {
        id: probe
        easing.type: Easing.BezierSpline
    }
    // The largest gap over 0..1 between Qt's reading of `curve` and `want`.
    function worstGap(curve, want) {
        probe.easing.bezierCurve = curve
        let worst = 0
        for (let i = 0; i <= 500; ++i) {
            const p = i / 500
            worst = Math.max(worst, Math.abs(probe.easing.valueForProgress(p) - want(p)))
        }
        return worst
    }
    // A spring's step response at t s, in the amplitude and phase form: not the form Motion uses.
    function response(spring, t) {
        const w = 2 * Math.PI / spring.response, z = spring.damping
        if (z === 1)
            return 1 - Math.exp(-w * t) * (1 + w * t)
        const root = Math.sqrt(1 - z * z)
        return 1 - Math.exp(-z * w * t) / root * Math.sin(w * root * t + Math.acos(z))
    }
    // The first ms at which a spring's response reaches `share`, by a scan in 0.01 ms steps.
    function firstReach(spring, share) {
        for (let ms = 0; ms <= spring.duration; ms += 0.01) {
            if (response(spring, ms / 1000) >= share)
                return ms
        }
        return spring.duration
    }
    function endsAtOne(curve) {
        return curve[curve.length - 2] === 1 && curve[curve.length - 1] === 1
    }
    // y = x in `segments` equal segments.
    function straight(segments) {
        const curve = []
        for (let i = 0; i < segments; ++i) {
            const third = 1 / (3 * segments), x0 = i / segments
            curve.push(x0 + third, x0 + third, x0 + 2 * third, x0 + 2 * third, (i + 1) / segments, (i + 1) / segments)
        }
        curve[curve.length - 2] = 1
        curve[curve.length - 1] = 1
        return curve
    }

    Component.onCompleted: {
        // Each spring settles in one of the app's motion durations.
        const designed = { smooth: Theme.duration.settle, snappy: Theme.duration.push, bouncy: Theme.duration.push,
                           quick: Theme.duration.base, shell: Theme.duration.settle }
        for (const name in designed) {
            const spring = Theme.spring[name]
            const curve = spring.curve
            check(spring.duration === designed[name], name + " lasts " + designed[name] + " ms, got " + spring.duration)
            check(endsAtOne(curve), name + " ends at (1, 1)")
            check(curve.length / 6 <= 9, name + " has room for a delay in Qt's 10 segments, has " + curve.length / 6)
            const off = worstGap(curve, p => response(spring, p * spring.duration / 1000))
            check(off <= 0.002, name + ": Qt plays the curve within 0.002 of the spring, off by " + off)
            const read = worstGap(curve, p => Motion.ease(curve, p))
            check(read < 1e-6, name + ": Motion.ease reads the curve as Qt does, off by " + read)
        }

        const quick = Motion.springAt("quick", 0.9)
        check(Math.abs(quick - 58) <= 2, "quick reaches 90 % at about 58 ms, got " + quick)
        for (const [name, share] of [["quick", 0.9], ["smooth", 0.5], ["bouncy", 0.5], ["bouncy", 1], ["snappy", 1], ["shell", 0.25]]) {
            const at = Motion.springAt(name, share), want = firstReach(Theme.spring[name], share)
            check(Math.abs(at - want) < 0.02, name + " first reaches " + share + " at " + want + " ms, got " + at)
        }
        check(Motion.springAt("smooth", 1) === Theme.spring.smooth.duration,
              "a share that a spring never reaches gives its duration")

        // The Send icon's hop is keyframes at the offsets 0.4 and 0.41 of one 300 ms ease-out. A
        // web animation puts a keyframe where the eased way reaches its offset: the icon is gone
        // at 79.8 ms and back at 82.1 ms, not at 120 and 123 ms.
        const out = [0, 0, 0.58, 1, 1, 1]
        const peak = Motion.reach(out, 0.4), back = Motion.reach(out, 0.41)
        check(Math.abs(peak * 300 - 79.8) <= 1, "the hop peaks at 79.8 ms, got " + peak * 300)
        check(Math.abs(back * 300 - 82.1) <= 1, "the icon is back at 82.1 ms, got " + back * 300)
        const rising = { smooth: Theme.spring.smooth.curve, quick: Theme.spring.quick.curve,
                         standard: Theme.easing.standard, enter: Theme.easing.enter, out: out }
        for (const name in rising) {
            for (const share of [0.01, 0.25, 0.5, 0.9, 0.999]) {
                const t = Motion.reach(rising[name], share), reached = Motion.ease(rising[name], t)
                check(Math.abs(reached - share) < 1e-9, name + " reaches " + share + " at " + t + ", where it is " + reached)
            }
            check(Motion.reach(rising[name], 1.5) === 1, name + ": a share it never reaches gives 1")
        }

        // Parts of each curve, the hop's three parts among them.
        const curves = { smooth: Theme.spring.smooth.curve, bouncy: Theme.spring.bouncy.curve,
                         standard: Theme.easing.standard, enter: Theme.easing.enter, out: out }
        for (const name in curves) {
            const curve = curves[name]
            for (const [t0, t1] of [[0, 1], [0, 0.25], [0.25, 1], [0.1, 0.7], [0, peak], [peak, back], [back, 1]]) {
                const part = Motion.split(curve, t0, t1)
                const y0 = Motion.ease(curve, t0), y1 = Motion.ease(curve, t1)
                const whole = u => (Motion.ease(curve, t0 + u * (t1 - t0)) - y0) / (y1 - y0)
                const what = name + " from " + t0 + " to " + t1
                check(endsAtOne(part), what + ": the part ends at (1, 1)")
                let exact = 0
                for (let i = 0; i <= 100; ++i)
                    exact = Math.max(exact, Math.abs(Motion.ease(part, i / 100) - whole(i / 100)))
                check(exact < 1e-6, what + ": the part moves as that part of the curve, off by " + exact)
                const off = worstGap(part, whole)
                check(off < 1e-3, what + ": Qt plays the part as that part of the curve, off by " + off)
            }
        }
        check(Motion.split(Theme.spring.smooth.curve, 0.5, 0.5).join() === Theme.easing.linear.join(),
              "a part with no time is linear")

        const smooth = Theme.spring.smooth.curve
        const late = Motion.delayed(smooth, 60, 680), still = 60 / 680
        check(endsAtOne(late), "a delayed curve ends at (1, 1)")
        const off = worstGap(late, p => p <= still ? 0 : Motion.ease(smooth, (p - still) / (1 - still)))
        check(off < 1e-6, "a delayed curve waits 60 of 680 ms, then plays the curve, off by " + off)
        check(Motion.delayed(smooth, 0, 680).join() === smooth.join(), "no delay keeps the curve")

        // Qt plays 10 segments of a curve at most and writes past its lists for more: a curve of
        // 9 segments waits in 10, a curve of 10 cannot wait.
        const nine = Motion.delayed(straight(9), 60, 680)
        check(nine.length / 6 === 10, "a curve of 9 segments waits in 10, got " + nine.length / 6)
        const offNine = worstGap(nine, p => p <= still ? 0 : (p - still) / (1 - still))
        check(offNine < 1e-6, "Qt plays the 10 segments, off by " + offNine)
        let refused = ""
        try {
            Motion.delayed(straight(10), 60, 680)
        } catch (e) {
            refused = e.message
        }
        check(refused.indexOf("no room for a delay") >= 0, "a curve of 10 segments cannot wait, got \"" + refused + "\"")
    }
}
