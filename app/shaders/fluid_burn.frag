#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;
uniform float uIntensity;
uniform float uFromTop;

out vec4 fragColor;

// The burn line itself always occupies this many logical pixels from the
// clipping edge, whatever the painted strip's height is. The strip is taller
// than this so embers have somewhere to travel; keeping the flame measured in
// pixels means changing that height moves nothing in the flame.
const float kBandPx = 24.0;

// Hash without sine (Dave Hoskins). The old
// `fract(p * vec2(123.34, 345.45))` variant repeats on a coarse lattice, and
// those repeats are what read as pixellation once the noise is stacked four
// octaves deep — the same blocks landing in the same places every octave.
float hash(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  // Quintic, not cubic. Cubic smoothstep matches value and first derivative at
  // a cell boundary but not the second, and that discontinuity is visible as
  // a faint square grid across the flame — the "digitizing". Quintic matches
  // the second derivative too, which is what removes it.
  f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
             mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x),
             f.y);
}

// Each octave is rotated as well as scaled. Without this every octave shares
// the same axes, so their grids stack up instead of cancelling and the result
// keeps a horizontal/vertical weave no matter how many octaves are added.
const mat2 kSpin = mat2(0.8443, 0.5358, -0.5358, 0.8443);

float fbm(vec2 p) {
  float value = 0.0;
  float amplitude = 0.56;
  for (int i = 0; i < 5; i++) {
    value += amplitude * noise(p);
    p = kSpin * p * 2.02 + vec2(17.1, 9.2);
    amplitude *= 0.50;
  }
  return value;
}

float ridged(vec2 p) {
  float ridge = 0.0;
  float amplitude = 0.58;
  for (int i = 0; i < 5; i++) {
    ridge += amplitude * (1.0 - abs(2.0 * noise(p) - 1.0));
    p = kSpin * p * 2.11 + vec2(11.7, 18.2);
    amplitude *= 0.50;
  }
  return ridge;
}

// Embers thrown off the burn line. Each layer is a row of cells; a cell holds
// one ember whose speed, size, lifetime and lane are hashed from the cell id,
// so they rise at their own rates instead of marching in step. `dPx` is the
// distance inward from the clipping edge, in pixels.
float embers(vec2 fragPx, float dPx, float t) {
  float sum = 0.0;
  for (int layer = 0; layer < 3; layer++) {
    float fl = float(layer);
    float cell = 26.0 + fl * 15.0;
    float x = fragPx.x / cell;
    float id = floor(x);
    float r1 = hash(vec2(id, fl * 7.3 + 0.5));
    float r2 = hash(vec2(id * 1.7 + 3.1, fl * 2.9 + 1.5));
    float r3 = hash(vec2(id * 0.7 - 5.3, fl * 4.1 + 2.5));
    float life = 0.70 + r2 * 0.70;
    float phase = fract(t / life + r1 * 7.0);
    float speed = 30.0 + r1 * 40.0;
    // Sway grows with age: an ember leaves the flame straight and wanders as
    // it slows, which is what stops the rows reading as a rising grid.
    float sway = sin(t * (1.7 + r3) + r2 * 6.283) * (1.5 + r3 * 4.0) * phase;
    float lane = (0.2 + r2 * 0.6) * cell + sway;
    float dx = fract(x) * cell - lane;
    float dy = dPx - phase * life * speed;
    float rad = 0.9 + r3 * 1.4;
    float glow = exp(-(dx * dx + dy * dy) / (rad * rad) * 0.8);
    // Born bright at the flame, gone by the end of its life.
    float fade = (1.0 - phase) * (1.0 - phase) * smoothstep(0.0, 0.10, phase);
    sum += glow * fade;
  }
  return sum;
}

void main() {
  vec2 fc = FlutterFragCoord().xy;
  // Pixels inward from the edge the burn is anchored to.
  float dPx = uFromTop > 0.5 ? fc.y : (uSize.y - fc.y);
  vec2 uv = vec2(fc.x / uSize.x, 0.0);
  // Position within the flame band, 1.0 at the edge falling to 0 at its inner
  // limit. Everything the flame draws is written against this, so the strip
  // can be as tall as the embers need without stretching the flame.
  float by = 1.0 - clamp(dPx / kBandPx, 0.0, 1.0);
  float t = uTime * 1.65;

  // Two-stage domain warp: the warp is itself warped. One stage bends noise
  // into ribbons; the second is what makes those ribbons curl back on
  // themselves the way a liquid does rather than merely leaning.
  vec2 q = vec2(
    fbm(vec2(uv.x * 3.1 + t * 0.18, t * 0.13)),
    fbm(vec2(uv.x * 5.2 - t * 0.11, t * 0.21))
  ) - 0.5;
  vec2 warp = vec2(
    fbm(vec2(uv.x * 4.4, t * 0.16) + q * 1.9),
    fbm(vec2(uv.x * 2.7 - t * 0.09, t * 0.19) + q * 2.3)
  ) - 0.5;

  float broad = ridged(vec2(uv.x * 3.6, t * 0.23) + warp * 1.55 + q * 0.45);
  float micro = ridged(vec2(uv.x * 17.0 - t * 0.62, by * 9.0 + t * 0.37));
  float tendril = pow(clamp(broad, 0.0, 1.0), 3.5);
  float frontier = 0.975 - tendril * (0.09 + micro * 0.13);
  float below = smoothstep(frontier - 0.008, frontier + 0.045, by);
  float core = 1.0 - smoothstep(0.0, 0.014, abs(by - frontier));
  float halo = 1.0 - smoothstep(0.006, 0.105, abs(by - frontier));
  float sparks = pow(clamp(micro, 0.0, 1.0), 8.0) * halo;

  vec3 deep = vec3(0.012, 0.16, 0.15);
  vec3 emerald = vec3(0.10, 1.00, 0.50);
  vec3 cyan = vec3(0.12, 0.85, 1.00);
  vec3 hot = vec3(0.83, 1.00, 0.96);
  vec3 color = mix(deep, emerald, smoothstep(0.04, 0.58, halo));
  color = mix(color, cyan, smoothstep(0.24, 0.78, broad));
  color = mix(color, hot, core * 0.96 + sparks * 0.72);

  float seam = smoothstep(0.965, 1.0, by);
  color = mix(color, hot, seam * 0.88);
  float alpha = max(below * 0.92, halo * 0.52);
  alpha = max(alpha, core);
  alpha = max(alpha, seam * 0.96);

  // Embers ride on top of the flame, lit hot at their heart and emerald at
  // their edge so they read as thrown-off light rather than pasted-on dots.
  float spark = embers(fc, dPx, uTime);
  vec3 sparkColor = mix(emerald, hot, clamp(spark * 1.7, 0.0, 1.0));
  color = mix(color, sparkColor, clamp(spark * 1.25, 0.0, 1.0));
  alpha = max(alpha, clamp(spark * 1.15, 0.0, 1.0));

  alpha *= uIntensity;
  // Ordered-free dither, one 8-bit step wide. Long smoothstep ramps across a
  // handful of colours quantise into visible stripes on an 8-bit surface, and
  // those stripes are the other half of what reads as digital.
  color += (hash(fc + uTime) - 0.5) / 255.0;
  fragColor = vec4(color * alpha, alpha);
}
