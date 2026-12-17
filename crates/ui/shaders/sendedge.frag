// The light of a message on its way (SendEdge.qml), drawn as the design's CSS draws it: a 1 px
// ring inside the host's edge; a band of light, a 105° linear-gradient box 2.8 host widths wide
// with stops at 40/50/60 %, masked to that ring, and a 7 % fill band (42/50/58 %) over the host;
// the seal, `0 0 0 1px seal, 0 0 <blur> <spread> halo` outside the edge. The halo's blur is the
// exact Gaussian of boxshadow.frag.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;          // the effect in px: the host and the halo's reach around it
    vec4 box;           // the host inside the effect: x, y, width, height
    float radius;
    vec4 ring;          // the ring's color, premultiplied: send-edge-base or send-edge-failed
    vec4 still;         // send-edge-still, mixed in by `stillness`
    float stillness;
    float ringOpacity;
    vec4 accent;        // the band's color
    float band;         // the band's opacity
    float phase;        // the band's place on its sweep: its fraction
    float seal;         // 0 none; 0 to 1 the seal comes (linear); 1 to 2 it goes (eased); 2 done
    vec4 sealColor;
    vec4 haloColor;
};

const int SAMPLES = 12;
const float PI = 3.14159265;
// The gradient's direction, 105°: right and 15° down.
const vec2 DIR = vec2(0.96592583, 0.25881905);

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

// The blurred coverage along x of a rounded box's row at height y (from the box's center).
float rowX(float x, float y, vec2 half_, float corner, float sigma) {
    float delta = min(half_.y - corner - abs(y), 0.0);
    float curved = half_.x - corner + sqrt(max(0.0, corner * corner - delta * delta));
    vec2 integral = 0.5 + 0.5 * erf2((x + vec2(-curved, curved)) * (sqrt(0.5) / sigma));
    return integral.y - integral.x;
}

// A rounded box (p from its center) blurred by a Gaussian: exact along x, a midpoint sum along y.
float blurredBox(vec2 p, vec2 half_, float corner, float sigma) {
    float start = clamp(-3.0 * sigma, p.y - half_.y, p.y + half_.y);
    float end = clamp(3.0 * sigma, p.y - half_.y, p.y + half_.y);
    float step_ = (end - start) / float(SAMPLES);
    float y = start + step_ * 0.5;
    float value = 0.0;
    for (int i = 0; i < SAMPLES; ++i) {
        value += rowX(p.x, p.y - y, half_, corner, sigma) * gaussian(y, sigma) * step_;
        y += step_;
    }
    return value;
}

void main() {
    vec2 at = qt_TexCoord0 * size;
    vec2 half_ = box.zw * 0.5;
    vec2 p = at - (box.xy + half_);
    float r = min(radius, min(half_.x, half_.y));
    float d = roundBox(p, half_, r);
    // One screen pixel in px, so the edges stay one device pixel soft at any scale.
    float pixel = max(length(vec2(dFdx(d), dFdy(d))), 1e-4);
    float shape = clamp(0.5 - d / pixel, 0.0, 1.0);
    // The ring: the shape less the shape 1 px inside it (its corners 1 px smaller).
    float edge = shape - clamp(0.5 - (d + 1.0) / pixel, 0.0, 1.0);

    vec4 color = mix(ring, still, stillness) * (ringOpacity * edge);

    if (band > 0.0) {
        // The box's center sweeps from -0.76 to 1.76 host widths. A host taller than about three
        // widths sweeps further, so the band is off the host at both ends of a lap.
        vec2 host = box.zw;
        float span = 2.8 * host.x * DIR.x + host.y * DIR.y;
        float reach = 0.5 * host.y * DIR.y / DIR.x + 0.1 * span / DIR.x;
        float start = min(-0.76 * host.x, -reach);
        float end = max(1.76 * host.x, host.x + reach);
        vec2 center = vec2(mix(start, end, fract(phase)), 0.5 * host.y);
        float along = dot(at - box.xy - center, DIR) / span;
        vec4 line = accent * (clamp(1.0 - abs(along) / 0.1, 0.0, 1.0) * edge * band);
        color = line + color * (1.0 - line.a);
        vec4 fill = accent * (0.07 * clamp(1.0 - abs(along) / 0.08, 0.0, 1.0) * shape * band);
        color = fill + color * (1.0 - fill.a);
    }

    if (seal > 0.0 && seal < 2.0) {
        float coming = clamp(seal, 0.0, 1.0);
        float going = clamp(seal - 1.0, 0.0, 1.0);
        float opacity = coming * (1.0 - going);
        float sigma = max(4.0 * coming, 0.05);
        float spread = 4.0 * going;
        float outside = 1.0 - shape;
        float halo = blurredBox(p, half_ + spread, r + spread, sigma) * outside;
        float ringOut = clamp(0.5 - (d - 1.0) / pixel, 0.0, 1.0) - shape;
        vec4 sealed = sealColor * ringOut;
        sealed += haloColor * ((1.0 - going) * halo) * (1.0 - sealed.a);
        sealed *= opacity;
        color = sealed + color * (1.0 - sealed.a);
    }

    fragColor = color * qt_Opacity;
}
