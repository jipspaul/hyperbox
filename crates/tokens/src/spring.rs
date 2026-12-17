//! Springs as UIKit and SwiftUI define them: `spring(response, damping)`, the response in seconds
//! and the damping fraction (1 has no bounce). Each spring is sampled one time into an
//! Easing.BezierSpline curve with a fixed duration. A motion then runs on a render-thread animator,
//! and a delay that is a share of a spring stays exact. QML's SpringAnimation has other parameters,
//! no duration, and runs on the GUI thread.

use std::f64::consts::TAU;

use crate::Error;

/// The settle rule the send motions were designed with: the duration is the first 5 ms step, from
/// 50 ms, from which the response stays within 0.1 % of its end for 300 ms, read every 10 ms.
const SETTLE_SHARE: f64 = 0.001;
const FIRST_MS: u32 = 50;
const STEP_MS: usize = 5;
const HOLD_MS: u32 = 300;
const HOLD_STEP_MS: usize = 10;
/// A spring that has not settled by then is an error in the tokens.
const LONGEST_MS: u32 = 4000;

/// The knots of a curve sit on this grid of its progress, so they print short.
const GRID: u32 = 200;
/// How far a segment may go from the response. The last segment also takes the gap that the settle
/// rule leaves at the end (at most 0.1 %), because the curve ends at exactly (1, 1).
const FIT_TOLERANCE: f64 = 0.0005;
/// The points read on a segment to check its fit.
const FIT_SAMPLES: u32 = 64;
/// The most segments a curve may have. Qt's BezierEase keeps the segments of a curve in fixed
/// lists of 10 and writes past them when a curve has more (qeasingcurve.cpp in Qt 6.12), and
/// Motion.delayed adds one segment.
const MAX_SEGMENTS: usize = 9;

/// A spring: its response in seconds and its damping fraction, in (0, 1].
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Spring {
    pub response: f64,
    pub damping: f64,
}

impl Spring {
    /// `"spring(0.42, 1)"`. A damping above 1 is refused: the response below is the one of a
    /// spring that bounces, and of the critical spring.
    pub fn parse(value: &str) -> Result<Self, Error> {
        let bad = || {
            Error::new(format!(
                "not a spring(response, damping) with a damping in (0, 1]: {value:?}"
            ))
        };
        let inner = value
            .trim()
            .strip_prefix("spring(")
            .and_then(|v| v.strip_suffix(')'))
            .ok_or_else(bad)?;
        let nums: Vec<f64> = inner
            .split(',')
            .map(|n| n.trim().parse())
            .collect::<Result<_, _>>()
            .map_err(|_| bad())?;
        let [response, damping]: [f64; 2] = nums.try_into().map_err(|_| bad())?;
        if !(response > 0.0 && response.is_finite() && damping > 0.0 && damping <= 1.0) {
            return Err(bad());
        }
        Ok(Self { response, damping })
    }

    /// The step response at `t` seconds: 0 at rest, 1 at its end, above 1 while it bounces.
    pub fn position(self, t: f64) -> f64 {
        let (w, z) = (TAU / self.response, self.damping);
        if z < 1.0 {
            let wd = w * (1.0 - z * z).sqrt();
            1.0 - (-z * w * t).exp() * ((wd * t).cos() + z * w / wd * (wd * t).sin())
        } else {
            1.0 - (-w * t).exp() * (1.0 + w * t)
        }
    }

    /// The slope of the step response at `t` seconds, per second.
    fn velocity(self, t: f64) -> f64 {
        let (w, z) = (TAU / self.response, self.damping);
        if z < 1.0 {
            let wd = w * (1.0 - z * z).sqrt();
            w * w / wd * (-z * w * t).exp() * (wd * t).sin()
        } else {
            w * w * t * (-w * t).exp()
        }
    }

    /// The duration in ms, by the settle rule.
    pub fn duration_ms(self) -> Result<u32, Error> {
        let settled = |ms: u32| {
            (0..HOLD_MS).step_by(HOLD_STEP_MS).all(|hold| {
                (1.0 - self.position(f64::from(ms + hold) / 1000.0)).abs() <= SETTLE_SHARE
            })
        };
        (FIRST_MS..LONGEST_MS)
            .step_by(STEP_MS)
            .find(|&ms| settled(ms))
            .ok_or_else(|| Error::new(format!("{self:?} does not settle in {LONGEST_MS} ms")))
    }

    /// The curve for Easing.BezierSpline, `[c1x, c1y, c2x, c2y, x, y, …]`: cubic Hermite segments
    /// through the response over its duration, each as long as the fit allows, to (1, 1). A spring
    /// that needs more than [`MAX_SEGMENTS`] is an error.
    pub fn curve(self) -> Result<Vec<f64>, Error> {
        let seconds = f64::from(self.duration_ms()?) / 1000.0;
        let at = |p: f64| self.position(p * seconds);
        let slope = |p: f64| self.velocity(p * seconds) * seconds;
        let end_gap = (1.0 - at(1.0)).abs();
        let mut curve = Vec::new();
        let (mut k0, mut y0, mut m0) = (0, 0.0, 0.0);
        while k0 < GRID {
            let x0 = grid(k0);
            let (k1, segment) = (k0 + 1..=GRID)
                .rev()
                .find_map(|k1| {
                    let (x1, last) = (grid(k1), k1 == GRID);
                    let y1 = if last { 1.0 } else { at(x1) };
                    let segment = hermite([x0, y0, m0], [x1, y1, slope(x1)]);
                    let allowed = FIT_TOLERANCE + if last { end_gap } else { 0.0 };
                    let fits = (1..=FIT_SAMPLES).all(|i| {
                        let x = x0 + (x1 - x0) * f64::from(i) / f64::from(FIT_SAMPLES);
                        (segment_at(x0, y0, &segment, x) - at(x)).abs() <= allowed
                    });
                    fits.then_some((k1, segment))
                })
                .ok_or_else(|| Error::new(format!("no curve fits {self:?}")))?;
            curve.extend_from_slice(&segment);
            (k0, y0, m0) = (k1, segment[5], slope(grid(k1)));
        }
        let segments = curve.len() / 6;
        if segments > MAX_SEGMENTS {
            return Err(Error::new(format!(
                "{self:?} needs {segments} curve segments, more than {MAX_SEGMENTS}: Qt plays 10 \
                 at most, and a delay adds one"
            )));
        }
        Ok(curve)
    }
}

fn grid(k: u32) -> f64 {
    f64::from(k) / f64::from(GRID)
}

/// The cubic Hermite segment between two knots `[x, y, slope]`, as the control points and the end
/// of a BezierSpline segment. Its x controls sit at the thirds, so x moves at a constant rate along
/// the segment, and QEasingCurve reads it as a line: no cubic solve, which Qt does only roughly.
/// Rounded to print short: at 9 decimals the thirds stay far inside Qt's test for a line.
fn hermite([x0, y0, m0]: [f64; 3], [x1, y1, m1]: [f64; 3]) -> [f64; 6] {
    let third = (x1 - x0) / 3.0;
    [
        round(x0 + third, 9),
        round(y0 + m0 * third, 5),
        round(x1 - third, 9),
        round(y1 - m1 * third, 5),
        x1,
        round(y1, 5),
    ]
}

/// The value at progress `x` of a segment that starts at (x0, y0), as QEasingCurve reads a
/// segment that is a line in x.
fn segment_at(x0: f64, y0: f64, segment: &[f64; 6], x: f64) -> f64 {
    let t = (x - x0) / (3.0 * (segment[0] - x0));
    let u = 1.0 - t;
    u * u * u * y0
        + 3.0 * u * u * t * segment[1]
        + 3.0 * u * t * t * segment[3]
        + t * t * t * segment[5]
}

fn round(v: f64, decimals: i32) -> f64 {
    let scale = 10f64.powi(decimals);
    (v * scale).round() / scale
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The largest gap the design allows between a curve and its spring.
    const CURVE_TOLERANCE: f64 = 0.002;

    fn springs() -> Vec<(String, Spring)> {
        crate::bundled()
            .spring
            .tokens
            .iter()
            .map(|t| {
                let name = t.name.trim_start_matches("spring-").to_string();
                (name, Spring::parse(&t.value).unwrap())
            })
            .collect()
    }

    fn spring(name: &str) -> Spring {
        springs().into_iter().find(|(n, _)| n == name).unwrap().1
    }

    /// A curve at progress `p`: the first segment that ends at or after `p`, as QEasingCurve picks
    /// it, solved for x by bisection, so the check does not take the curve's own reading.
    fn value(curve: &[f64], p: f64) -> f64 {
        let cubic = |p0: f64, p1: f64, p2: f64, p3: f64, s: f64| {
            let u = 1.0 - s;
            u * u * u * p0 + 3.0 * u * u * s * p1 + 3.0 * u * s * s * p2 + s * s * s * p3
        };
        if p <= 0.0 {
            return 0.0;
        }
        if p >= 1.0 {
            return 1.0;
        }
        let (mut x0, mut y0) = (0.0, 0.0);
        for s in curve.chunks(6) {
            if p <= s[4] {
                let (mut lo, mut hi) = (0.0, 1.0);
                for _ in 0..60 {
                    let mid = (lo + hi) / 2.0;
                    if cubic(x0, s[0], s[2], s[4], mid) < p {
                        lo = mid;
                    } else {
                        hi = mid;
                    }
                }
                return cubic(y0, s[1], s[3], s[5], (lo + hi) / 2.0);
            }
            (x0, y0) = (s[4], s[5]);
        }
        1.0
    }

    #[test]
    fn spring_durations_match_the_app_motion() {
        let durations: Vec<(String, u32)> = springs()
            .into_iter()
            .map(|(name, s)| (name, s.duration_ms().unwrap()))
            .collect();
        let designed = [
            ("smooth", 320),
            ("snappy", 200),
            ("bouncy", 200),
            ("quick", 140),
            ("shell", 320),
        ]
        .map(|(name, ms)| (name.to_string(), ms));
        assert_eq!(durations, designed);
    }

    /// Each curve, read as QEasingCurve reads it, stays within 0.002 of its spring's response and
    /// ends at (1, 1). Each segment is a line in x, so Qt never solves a cubic for it.
    #[test]
    fn spring_curves_fit_the_step_response() {
        for (name, spring) in springs() {
            let curve = spring.curve().unwrap();
            let seconds = f64::from(spring.duration_ms().unwrap()) / 1000.0;
            assert!(!curve.is_empty() && curve.len() % 6 == 0, "{name}");
            assert_eq!(
                curve[curve.len() - 2..],
                [1.0, 1.0],
                "{name} ends at (1, 1)"
            );
            let mut x0 = 0.0;
            for s in curve.chunks(6) {
                // QEasingCurve's factorT3 and factorT2: a line when both are near 0.
                let cubic = s[4] - x0 + 3.0 * s[0] - 3.0 * s[2];
                let square = 3.0 * x0 - 6.0 * s[0] + 3.0 * s[2];
                assert!(
                    cubic.abs() < 1e-6 && square.abs() < 1e-6,
                    "{name}: the segment to {} is not a line in x",
                    s[4]
                );
                assert!(s[4] > x0, "{name}: the knots go forward");
                x0 = s[4];
            }
            for i in 0..=2000 {
                let p = f64::from(i) / 2000.0;
                let gap = (value(&curve, p) - spring.position(p * seconds)).abs();
                assert!(gap <= CURVE_TOLERANCE, "{name} at {p}: off by {gap}");
            }
        }
    }

    /// Qt plays 10 segments of a curve at most, and Motion.delayed adds one: a spring that needs
    /// more than 9 (less damping bounces more times) is refused, so the generator fails.
    #[test]
    fn curves_keep_to_the_segments_qt_plays() {
        for (name, spring) in springs() {
            let segments = spring.curve().unwrap().len() / 6;
            assert!(segments <= MAX_SEGMENTS, "{name} has {segments} segments");
        }
        let segments = |damping| {
            Spring {
                response: 0.36,
                damping,
            }
            .curve()
            .map(|curve| curve.len() / 6)
        };
        assert_eq!(segments(0.48), Ok(9));
        // 10 and 12 segments.
        for damping in [0.47, 0.4] {
            let refused = segments(damping).unwrap_err().to_string();
            assert!(refused.contains("curve segments"), "{damping}: {refused}");
        }
    }

    #[test]
    fn bouncy_overshoots_and_smooth_does_not() {
        let read = |name: &str| {
            let curve = spring(name).curve().unwrap();
            (0..=1000)
                .map(|i| value(&curve, f64::from(i) / 1000.0))
                .collect::<Vec<_>>()
        };
        let peak = read("bouncy").into_iter().fold(f64::MIN, f64::max);
        assert!(peak > 1.05, "bouncy peaks at {peak}");
        let smooth = read("smooth");
        assert!(
            smooth.windows(2).all(|w| w[1] >= w[0]) && smooth.iter().all(|v| *v <= 1.0),
            "smooth rises to 1 and stops there"
        );
    }

    #[test]
    fn other_springs_are_refused() {
        assert_eq!(
            Spring::parse(" spring(0.42, 1) "),
            Ok(Spring {
                response: 0.42,
                damping: 1.0
            })
        );
        for v in [
            "",
            "spring()",
            "spring(0.4)",
            "spring(0.4, 1, 2)",
            "spring(0, 1)",
            "spring(-1, 0.5)",
            "spring(0.4, 0)",
            "spring(0.4, 1.2)",
            "spring(inf, 1)",
            "spring(NaN, 1)",
            "spring(a, b)",
            "cubic-bezier(0.2, 0, 0, 1)",
        ] {
            assert!(Spring::parse(v).is_err(), "{v}");
        }
        let slow = Spring {
            response: 30.0,
            damping: 1.0,
        };
        assert!(slow.duration_ms().is_err() && slow.curve().is_err());
    }
}
