// One opaque surface between two places (SendShell.qml): a rounded rectangle that moves from one
// rect to another on a spring, with the look of a Surface at each end (the blur layers, the ring,
// the fill and the top highlight, drawn as Surface draws them), and two contents inside it, each
// at its own place and fading over its own window of the motion's time. At t = 1 it draws what
// a Surface draws there.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;              // the effect in px
    float dpr;              // device px per px: contents sit on whole device px
    float t;                // the motion's time, 0 to 1, linear
    float omega;            // the spring's natural frequency times its duration (rad)
    float zeta;             // its damping fraction
    vec4 fromBox;           // the two ends in the effect's px: x, y, width, height
    vec4 toBox;
    float fromRadius;
    float toRadius;
    vec4 fromColor;         // the fills, premultiplied
    vec4 toColor;
    vec4 fromShadow1;       // each end's two blur layers: x, y, blur, spread; then the color
    vec4 fromShadow1Color;
    vec4 fromShadow2;
    vec4 fromShadow2Color;
    vec4 toShadow1;
    vec4 toShadow1Color;
    vec4 toShadow2;
    vec4 toShadow2Color;
    vec4 fromRing;          // the sharp ring around each end, and its width
    float fromRingWidth;
    vec4 toRing;
    float toRingWidth;
    vec4 fromHighlight;     // the inset top highlight
    vec4 toHighlight;
    vec4 outgoingBox;       // x: its place (0 scaled with the width, 1 centered, 2 top left); zw: its size
    vec2 outgoingWindow;    // the time it fades out over
    vec4 incomingBox;
    vec2 incomingWindow;    // the time it fades in over
};

layout(binding = 1) uniform sampler2D outgoing;
layout(binding = 2) uniform sampler2D incoming;

const int SAMPLES = 12;
const float PI = 3.14159265;

// The step response of a spring with this frequency and damping at time t (UIKit's springs).
float spring(float x) {
    if (x >= 1.0) return 1.0;
    float w = omega * max(x, 0.0);
    if (zeta >= 0.9999) return 1.0 - exp(-w) * (1.0 + w);
    float damped = sqrt(1.0 - zeta * zeta);
    return 1.0 - exp(-zeta * w) * (cos(damped * w) + zeta / damped * sin(damped * w));
}

float roundBox(vec2 p, vec2 half_, float r) {
    vec2 q = abs(p) - half_ + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec2 erf2(vec2 x) {
    vec2 s = sign(x), a = abs(x);
    x = 1.0 + (0.278393 + (0.230389 + 0.000972 * a + 0.078108 * a * a) * a) * a;
    x *= x;
    return s - s / (x * x);
}

float gaussian(float x, float sigma) {
    return exp(-(x * x) / (2.0 * sigma * sigma)) / (sqrt(2.0 * PI) * sigma);
}

float rowX(float x, float y, vec2 half_, float corner, float sigma) {
    float delta = min(half_.y - corner - abs(y), 0.0);
    float curved = half_.x - corner + sqrt(max(0.0, corner * corner - delta * delta));
    vec2 integral = 0.5 + 0.5 * erf2((x + vec2(-curved, curved)) * (sqrt(0.5) / sigma));
    return integral.y - integral.x;
}

// One CSS box-shadow blur layer, as boxshadow.frag draws it: the shell's shape moved by the
// offset and grown by the spread, blurred by a Gaussian of sigma = blur / 2.
vec4 shadow(vec4 layer, vec4 color, vec2 p, vec2 half_, float r) {
    if (color.a <= 0.0) return vec4(0.0);
    vec2 h = half_ + layer.w;
    float corner = max(0.0, r + layer.w);
    float sigma = max(layer.z * 0.5, 0.05);
    vec2 q = p - layer.xy;
    float start = clamp(-3.0 * sigma, q.y - h.y, q.y + h.y);
    float end = clamp(3.0 * sigma, q.y - h.y, q.y + h.y);
    float step_ = (end - start) / float(SAMPLES);
    float y = start + step_ * 0.5;
    float value = 0.0;
    for (int i = 0; i < SAMPLES; ++i) {
        value += rowX(q.x, q.y - y, h, corner, sigma) * gaussian(y, sigma) * step_;
        y += step_;
    }
    return color * value;
}

float reach(vec4 layer) {
    return 1.5 * layer.z + layer.w + max(abs(layer.x), abs(layer.y));
}

// Where a content's pixels are: its top left and its size on screen.
vec4 placed(vec4 content, vec4 shell) {
    vec2 natural = floor(content.zw * dpr + 0.5) / dpr;
    vec2 at = shell.xy;
    vec2 sized = natural;
    if (content.x < 0.5)
        sized = natural * (shell.z / max(natural.x, 1e-4));
    else if (content.x < 1.5)
        at = shell.xy + (shell.zw - natural) * 0.5;
    at = floor(at * dpr + 0.5) / dpr;
    return vec4(at, sized);
}

float faded(vec2 window, bool in_) {
    float k = clamp((t - window.x) / max(window.y - window.x, 1e-4), 0.0, 1.0);
    return in_ ? k : 1.0 - k;
}

void main() {
    vec2 at = qt_TexCoord0 * size;
    float p = spring(t);
    float look = clamp(p, 0.0, 1.0);
    vec4 shell = mix(fromBox, toBox, p);
    vec2 half_ = shell.zw * 0.5;
    vec2 q = at - (shell.xy + half_);
    float r = clamp(mix(fromRadius, toRadius, look), 0.0, min(half_.x, half_.y));
    float d = roundBox(q, half_, r);
    // One screen pixel in px, so edges stay one device pixel soft at any scale.
    float pixel = max(length(vec2(dFdx(d), dFdy(d))), 1e-4);
    float shape = clamp(0.5 - d / pixel, 0.0, 1.0);
    float lowered = clamp(0.5 - roundBox(q - vec2(0.0, 1.0), half_, r) / pixel, 0.0, 1.0);

    // The contents, sampled before any branch on the pixel (a mipmap needs its neighbours).
    vec4 out_ = placed(outgoingBox, shell);
    vec2 outUv = (at - out_.xy) / max(out_.zw, vec2(1e-4));
    vec4 outColor = texture(outgoing, outUv);
    vec4 in_ = placed(incomingBox, shell);
    vec2 inUv = (at - in_.xy) / max(in_.zw, vec2(1e-4));
    vec4 inColor = texture(incoming, inUv);

    vec4 shadow1 = mix(fromShadow1, toShadow1, look);
    vec4 shadow1Color = mix(fromShadow1Color, toShadow1Color, look);
    vec4 shadow2 = mix(fromShadow2, toShadow2, look);
    vec4 shadow2Color = mix(fromShadow2Color, toShadow2Color, look);
    float ringWidth = mix(fromRingWidth, toRingWidth, look);
    if (d > max(max(reach(shadow1), reach(shadow2)), ringWidth) + 1.0) {
        fragColor = vec4(0.0);
        return;
    }

    vec4 fill = mix(fromColor, toColor, look);
    vec4 color = vec4(0.0);
    // Under an opaque fill the shadows never show.
    if (shape < 1.0 || fill.a < 1.0) {
        color = shadow(shadow2, shadow2Color, q, half_, r);
        vec4 first = shadow(shadow1, shadow1Color, q, half_, r);
        color = first + color * (1.0 - first.a);
        vec4 ring = mix(fromRing, toRing, look) * (clamp(0.5 - (d - ringWidth) / pixel, 0.0, 1.0) - shape);
        color = ring + color * (1.0 - ring.a);
    }
    vec4 surface = fill * shape;
    color = surface + color * (1.0 - surface.a);
    vec4 highlight = mix(fromHighlight, toHighlight, look) * max(shape - lowered, 0.0);
    color = highlight + color * (1.0 - highlight.a);

    float outInside = step(0.0, outUv.x) * step(outUv.x, 1.0) * step(0.0, outUv.y) * step(outUv.y, 1.0);
    vec4 outgoingColor = outColor * (outInside * shape * (outgoingBox.z > 0.0 ? faded(outgoingWindow, false) : 0.0));
    color = outgoingColor + color * (1.0 - outgoingColor.a);
    float inInside = step(0.0, inUv.x) * step(inUv.x, 1.0) * step(0.0, inUv.y) * step(inUv.y, 1.0);
    vec4 incomingColor = inColor * (inInside * shape * (incomingBox.z > 0.0 ? faded(incomingWindow, true) : 0.0));
    color = incomingColor + color * (1.0 - incomingColor.a);

    fragColor = color * qt_Opacity;
}
