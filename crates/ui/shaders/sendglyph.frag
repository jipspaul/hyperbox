// The send plane or the check of Icons.paths ("send": M22 2 l-7 20-4-9-9-4Z M22 2 11 13; "check":
// M20 6 9 17l-5-5), stroked with round caps and joins on the 24 grid, so it draws in, turns round
// and flies on the render thread. A pixel's coverage is the one Qt's curve renderer gives an Icon
// stroke (shapestroke.frag): a pixel is a diamond, and its share inside each edge of the stroke is
// taken in device pixels along the stroke's normal. The strokes are one shape, as the browser
// draws them: at rest the check is the Icon pixel for pixel; Qt blends the plane's two subpaths
// over each other and cuts the edge of its sharp round joins, a few pixels the browser does not.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 color;       // premultiplied
    vec2 itemSize;    // the effect, in px: the glyph's box and `inset` around it
    float inset;      // px
    float box;        // the glyph's box (its size), in px
    float stroke;     // the stroke's width, on the 24 grid
    float drawn;      // each stroke shows its first `drawn` units, on the 24 grid
    float flip;       // 1 → -1: the glyph mirrored about the box's center
    float shape;      // 0: send, 1: check
};

// The nearest point to p on the shown part of a → b, a stroke whose part starts `before` units into
// its subpath. Keeps the nearest of all in `best` (the distance) and `nearest`.
void segment(vec2 p, vec2 a, vec2 b, float before, inout float best, inout vec2 nearest) {
    float unit = box / 24.0;
    vec2 ab = (b - a) * unit;
    float len = length(ab);
    float shown = clamp((drawn - before) * unit, 0.0, len);
    if (shown <= 0.0)
        return;
    vec2 from = a * unit;
    vec2 dir = ab / len;
    vec2 q = from + dir * clamp(dot(p - from, dir), 0.0, shown);
    float d = length(p - q);
    if (d < best) {
        best = d;
        nearest = q;
    }
}

// The share of a pixel (a diamond 1.414 px across) that lies on the inner side of an edge `x`
// device px away (x < 0: the pixel's center is inside).
float cover(float x) {
    float edge = max(0.0, 0.70710678 - abs(x));
    return clamp(step(0.0, -x) + sign(x) * edge * edge, 0.0, 1.0);
}

// The coverage of a stroke `width` px wide whose nearest point to p is `nearest`, `best` px away:
// each edge is measured in device px along the stroke's normal.
float stroked(vec2 p, float best, vec2 nearest, float width, vec2 dpdx, vec2 dpdy) {
    if (best >= 10000.0)
        return 0.0;
    vec2 n = best > 0.0 ? (p - nearest) / best : vec2(1.0, 0.0);
    float rate = max(length(vec2(dot(dpdx, n), dot(dpdy, n))), 0.000001);
    if (best < 0.01 * width)
        return min(1.0, width / rate);
    return cover((best - 0.5 * width) / rate) - cover((best + 0.5 * width) / rate);
}

void main() {
    // The flip is CSS's scaleX(f) translateX(1 - f px) about the box's center, read backwards: the
    // point of the unflipped glyph that lands on this pixel.
    vec2 screen = qt_TexCoord0 * itemSize - vec2(inset);
    float half_ = box * 0.5;
    float f = abs(flip) < 0.001 ? (flip < 0.0 ? -0.001 : 0.001) : flip;
    vec2 p = vec2(half_ + (screen.x - half_) / f - (1.0 - f), screen.y);
    // Device px of p per screen px: the window's ratio, any scale on the way, and the flip.
    vec2 dpdx = dFdx(p);
    vec2 dpdy = dFdy(p);

    float best = 10000.0;
    vec2 nearest = p;
    if (shape < 0.5) {
        float l1 = length(vec2(-7.0, 20.0));
        float l2 = length(vec2(-4.0, -9.0));
        segment(p, vec2(22.0, 2.0), vec2(15.0, 22.0), 0.0, best, nearest);
        segment(p, vec2(15.0, 22.0), vec2(11.0, 13.0), l1, best, nearest);
        segment(p, vec2(11.0, 13.0), vec2(2.0, 9.0), l1 + l2, best, nearest);
        segment(p, vec2(2.0, 9.0), vec2(22.0, 2.0), l1 + 2.0 * l2, best, nearest);
        segment(p, vec2(22.0, 2.0), vec2(11.0, 13.0), 0.0, best, nearest);
    } else {
        segment(p, vec2(20.0, 6.0), vec2(9.0, 17.0), 0.0, best, nearest);
        segment(p, vec2(9.0, 17.0), vec2(4.0, 12.0), length(vec2(11.0, 11.0)), best, nearest);
    }
    float coverage = stroked(p, best, nearest, stroke * box / 24.0, dpdx, dpdy);
    fragColor = color * (coverage * qt_Opacity);
}
