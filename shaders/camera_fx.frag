#version 460 core
// Camera FX: optional skin smoothing, then a color look from a tiled LUT.
//
// Used two ways (lib/camera_fx/):
//  * live preview / video playback: ImageFilter.shader. The engine fills
//    uSize and uTexture (the widget underneath).
//  * photo export: drawn on a Canvas with uTexture = the photo.
// The server applies the same look with ffmpeg lut3d (same source cube, see
// tools/luts/make_luts.py) and the same smoothing via ffmpeg bilateral.
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;        // input size in pixels
uniform float uIntensity;  // 0..1 mix of the look
uniform float uSmooth;     // 0..1 skin smoothing
uniform float uHasLut;     // 1 = apply the LUT
uniform float uIsFilter;   // 1 = running as ImageFilter (GLES needs a y flip)
uniform sampler2D uTexture;
uniform sampler2D uLut;    // 512x512: 8x8 tiles of 64x64, tile = blue, x = red, y = green

out vec4 fragColor;

vec3 applyLut(vec3 c) {
  float b = c.b * 63.0;
  float b0 = floor(b);
  float b1 = min(b0 + 1.0, 63.0);
  vec2 rg = c.rg * 63.0 + 0.5;                      // texel centre inside a tile
  vec2 t0 = vec2(mod(b0, 8.0), floor(b0 / 8.0)) * 64.0;
  vec2 t1 = vec2(mod(b1, 8.0), floor(b1 / 8.0)) * 64.0;
  vec3 c0 = texture(uLut, (t0 + rg) / 512.0).rgb;
  vec3 c1 = texture(uLut, (t1 + rg) / 512.0).rgb;
  return mix(c0, c1, b - b0);
}

// Edge-preserving blur (bilateral, 13 taps): smooths skin, keeps edges.
vec3 smoothSkin(vec2 uv, vec3 c, float flipY) {
  vec2 px = 1.0 / uSize;
  float r = mix(1.5, 4.5, uSmooth) * (max(uSize.x, uSize.y) / 1280.0);
  float sr = mix(0.05, 0.12, uSmooth);
  float k = 1.0 / (2.0 * sr * sr);
  vec3 sum = c;
  float wsum = 1.0;
  for (int i = 0; i < 6; i++) {
    float a = float(i) * 1.0471976;                 // 60 degrees
    vec2 d1 = vec2(cos(a), sin(a) * flipY) * r * px;
    vec2 d2 = vec2(cos(a + 0.5235988), sin(a + 0.5235988) * flipY) * 2.0 * r * px;
    vec3 s1 = texture(uTexture, uv + d1).rgb;
    vec3 s2 = texture(uTexture, uv + d2).rgb;
    vec3 e1 = s1 - c;
    vec3 e2 = s2 - c;
    float w1 = 0.8 * exp(-dot(e1, e1) * k);
    float w2 = 0.45 * exp(-dot(e2, e2) * k);
    sum += s1 * w1 + s2 * w2;
    wsum += w1 + w2;
  }
  return sum / wsum;
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  float flipY = 1.0;
#ifdef IMPELLER_TARGET_OPENGLES
  if (uIsFilter > 0.5) {
    uv.y = 1.0 - uv.y;
    flipY = -1.0;
  }
#endif
  vec4 src = texture(uTexture, uv);
  if (src.a <= 0.0) {
    fragColor = src;
    return;
  }
  vec3 c = src.rgb / src.a;                         // un-premultiply
  if (uSmooth > 0.001) {
    c = smoothSkin(uv, c, flipY);
  }
  if (uHasLut > 0.5) {
    c = mix(c, applyLut(clamp(c, 0.0, 1.0)), uIntensity);
  }
  fragColor = vec4(c * src.a, src.a);
}
