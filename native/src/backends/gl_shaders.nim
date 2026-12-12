## GLSL 330 Core shaders for native-ui Phase 7 rich visuals & media.
## Layer 3 (backends): zero imports.

const
  RectVertSrc* = """
#version 330 core
layout(location = 0) in vec2 aPos;
layout(location = 1) in vec2 aLocalPos;
layout(location = 2) in vec2 aHalfSize;
layout(location = 3) in vec4 aRadii;
layout(location = 4) in vec4 aEdges;
layout(location = 5) in vec4 aFillColor;
layout(location = 6) in vec4 aEdgeTop;
layout(location = 7) in vec4 aEdgeRight;
layout(location = 8) in vec4 aEdgeBottom;
layout(location = 9) in vec4 aEdgeLeft;
uniform vec2 uViewportSize;
out vec2 vLocalPos;
flat out vec2 vHalfSize;
flat out vec4 vRadii;
flat out vec4 vEdges;
flat out vec4 vFillColor;
flat out vec4 vEdgeTop;
flat out vec4 vEdgeRight;
flat out vec4 vEdgeBottom;
flat out vec4 vEdgeLeft;
void main() {
  vec2 ndc = (aPos / uViewportSize) * 2.0 - 1.0;
  gl_Position = vec4(ndc.x, -ndc.y, 0.0, 1.0);
  vLocalPos = aLocalPos;
  vHalfSize = aHalfSize;
  vRadii = aRadii;
  vEdges = aEdges;
  vFillColor = aFillColor;
  vEdgeTop = aEdgeTop;
  vEdgeRight = aEdgeRight;
  vEdgeBottom = aEdgeBottom;
  vEdgeLeft = aEdgeLeft;
}
"""

  RectFragSrc* = """
#version 330 core
in vec2 vLocalPos;
flat in vec2 vHalfSize;
flat in vec4 vRadii;
flat in vec4 vEdges;
flat in vec4 vFillColor;
flat in vec4 vEdgeTop;
flat in vec4 vEdgeRight;
flat in vec4 vEdgeBottom;
flat in vec4 vEdgeLeft;
out vec4 FragColor;

float sdBox4(vec2 p, vec2 b, vec4 rtltrbrbl) {
  vec4 r4 = vec4(rtltrbrbl.z, rtltrbrbl.y, rtltrbrbl.w, rtltrbrbl.x);
  r4.xy = (p.x > 0.0) ? r4.xy : r4.zw;
  float r = (p.y > 0.0) ? r4.x : r4.y;
  r = min(r, min(b.x, b.y));
  vec2 q = abs(p) - b + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vec4 pickEdgeCol(vec2 p, vec2 b, vec4 ew) {
  float bestD = 1e9;
  vec4 bestC = vEdgeTop;
  if (ew.x > 0.0) { float d = (p.y + b.y) / ew.x; if (d < bestD) { bestD = d; bestC = vEdgeTop; } }
  if (ew.y > 0.0) { float d = (b.x - p.x) / ew.y; if (d < bestD) { bestD = d; bestC = vEdgeRight; } }
  if (ew.z > 0.0) { float d = (b.y - p.y) / ew.z; if (d < bestD) { bestD = d; bestC = vEdgeBottom; } }
  if (ew.w > 0.0) { float d = (p.x + b.x) / ew.w; if (d < bestD) { bestD = d; bestC = vEdgeLeft; } }
  return bestC;
}

void main() {
  float d = sdBox4(vLocalPos, vHalfSize, vRadii);
  float aa = clamp(fwidth(d) * 0.45, 0.08, 0.50);
  float outerAlpha = 1.0 - smoothstep(-aa, aa, d);
  if (outerAlpha <= 0.001) discard;
  vec4 color = vFillColor;
  if (max(max(vEdges.x, vEdges.y), max(vEdges.z, vEdges.w)) > 0.0) {
    vec2 innerHalf = max(vHalfSize - vec2((vEdges.w + vEdges.y) * 0.5, (vEdges.x + vEdges.z) * 0.5), vec2(0.0));
    vec2 innerShift = vec2((vEdges.w - vEdges.y) * 0.5, (vEdges.x - vEdges.z) * 0.5);
    float maxB = max(max(vEdges.x, vEdges.y), max(vEdges.z, vEdges.w));
    vec4 innerRad = max(vRadii - vec4(maxB), vec4(0.0));
    float dIn = sdBox4(vLocalPos - innerShift, innerHalf, innerRad);
    float innerMask = 1.0 - smoothstep(-aa, aa, dIn);
    vec4 bCol = pickEdgeCol(vLocalPos, vHalfSize, vEdges);
    color = mix(bCol, vFillColor, innerMask);
  }
  FragColor = vec4(color.rgb, color.a * outerAlpha);
}
"""

  ShadowVertSrc* = """
#version 330 core
layout(location = 0) in vec2 aPos;
layout(location = 1) in vec2 aLocalPos;
layout(location = 2) in vec2 aHalfSize;
layout(location = 3) in vec2 aParams;
layout(location = 4) in vec4 aColor;
uniform vec2 uViewportSize;
out vec2 vLocalPos;
flat out vec2 vHalfSize;
flat out vec2 vParams;
flat out vec4 vColor;
void main() {
  vec2 ndc = (aPos / uViewportSize) * 2.0 - 1.0;
  gl_Position = vec4(ndc.x, -ndc.y, 0.0, 1.0);
  vLocalPos = aLocalPos;
  vHalfSize = aHalfSize;
  vParams = aParams;
  vColor = aColor;
}
"""

  ShadowFragSrc* = """
#version 330 core
in vec2 vLocalPos;
flat in vec2 vHalfSize;
flat in vec2 vParams;
flat in vec4 vColor;
out vec4 FragColor;

vec2 erfApprox(vec2 x) {
  vec2 s = sign(x);
  vec2 a = abs(x);
  vec2 t = 1.0 + (0.278393 + (0.230389 + 0.078108 * (a * a)) * a) * a;
  t *= t;
  return s - s / (t * t);
}

float boxShadowX(float x, float y, float sigma, float corner, vec2 halfS) {
  float delta = min(halfS.y - corner - abs(y), 0.0);
  float curved = halfS.x - corner + sqrt(max(0.0, corner * corner - delta * delta));
  vec2 integral = 0.5 + 0.5 * erfApprox((x + vec2(-curved, curved)) * (0.70710678 / sigma));
  return integral.y - integral.x;
}

void main() {
  float rad = min(vParams.x, min(vHalfSize.x, vHalfSize.y));
  float sigma = max(0.5, vParams.y * 0.5);
  float low = -vHalfSize.y - 3.0 * sigma;
  float high = vHalfSize.y + 3.0 * sigma;
  float stepY = (high - low) / 8.0;
  float acc = 0.0;
  for (int i = 0; i < 8; i++) {
    float sampleY = low + (float(i) + 0.5) * stepY;
    float dy = vLocalPos.y - sampleY;
    float weight = exp(-0.5 * (dy * dy) / (sigma * sigma)) / (2.506628 * sigma);
    if (abs(sampleY) <= vHalfSize.y) {
      acc += boxShadowX(vLocalPos.x, sampleY, sigma, rad, vHalfSize) * weight * stepY;
    }
  }
  if (acc <= 0.002) discard;
  FragColor = vec4(vColor.rgb, vColor.a * clamp(acc, 0.0, 1.0));
}
"""

  GradVertSrc* = """
#version 330 core
layout(location = 0) in vec2 aPos;
layout(location = 1) in vec2 aLocalPos;
uniform vec2 uViewportSize;
out vec2 vLocalPos;
void main() {
  vec2 ndc = (aPos / uViewportSize) * 2.0 - 1.0;
  gl_Position = vec4(ndc.x, -ndc.y, 0.0, 1.0);
  vLocalPos = aLocalPos;
}
"""

  GradFragSrc* = """
#version 330 core
in vec2 vLocalPos;
uniform vec2 uHalfSize;
uniform vec4 uRadii;
uniform int uKind;
uniform float uAngleRad;
uniform vec2 uCenter;
uniform int uStopCount;
uniform float uOffsets[8];
uniform vec4 uStopColors[8];
out vec4 FragColor;

float sdBox4(vec2 p, vec2 b, vec4 rtltrbrbl) {
  vec4 r4 = vec4(rtltrbrbl.z, rtltrbrbl.y, rtltrbrbl.w, rtltrbrbl.x);
  r4.xy = (p.x > 0.0) ? r4.xy : r4.zw;
  float r = (p.y > 0.0) ? r4.x : r4.y;
  r = min(r, min(b.x, b.y));
  vec2 q = abs(p) - b + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

void main() {
  float d = sdBox4(vLocalPos, uHalfSize, uRadii);
  float aa = clamp(fwidth(d) * 0.45, 0.08, 0.50);
  float alpha = 1.0 - smoothstep(-aa, aa, d);
  if (alpha <= 0.001) discard;
  float t = 0.0;
  if (uKind == 1) {
    vec2 dir = vec2(sin(uAngleRad), -cos(uAngleRad));
    float span = abs(dir.x) * (uHalfSize.x * 2.0) + abs(dir.y) * (uHalfSize.y * 2.0);
    t = clamp(dot(vLocalPos, dir) / max(1.0, span) + 0.5, 0.0, 1.0);
  } else {
    vec2 uv = (vLocalPos / max(uHalfSize * 2.0, vec2(1.0))) + vec2(0.5);
    t = clamp(length((uv - uCenter) * 2.0), 0.0, 1.0);
  }
  vec4 col = uStopColors[0];
  for (int i = 1; i < 8; i++) {
    if (i >= uStopCount) break;
    if (t >= uOffsets[i - 1]) {
      float frac = clamp((t - uOffsets[i - 1]) / max(0.0001, uOffsets[i] - uOffsets[i - 1]), 0.0, 1.0);
      col = mix(uStopColors[i - 1], uStopColors[i], frac);
    }
  }
  FragColor = vec4(col.rgb, col.a * alpha);
}
"""

  ImageVertSrc* = """
#version 330 core
layout(location = 0) in vec2 aPos;
layout(location = 1) in vec2 aUv;
layout(location = 2) in vec2 aLocalPos;
layout(location = 3) in vec2 aHalfSize;
layout(location = 4) in vec4 aRadii;
layout(location = 5) in vec4 aTint;
uniform vec2 uViewportSize;
out vec2 vUv;
out vec2 vLocalPos;
flat out vec2 vHalfSize;
flat out vec4 vRadii;
flat out vec4 vTint;
void main() {
  vec2 ndc = (aPos / uViewportSize) * 2.0 - 1.0;
  gl_Position = vec4(ndc.x, -ndc.y, 0.0, 1.0);
  vUv = aUv; vLocalPos = aLocalPos; vHalfSize = aHalfSize; vRadii = aRadii; vTint = aTint;
}
"""

  ImageFragSrc* = """
#version 330 core
in vec2 vUv;
in vec2 vLocalPos;
flat in vec2 vHalfSize;
flat in vec4 vRadii;
flat in vec4 vTint;
uniform sampler2D uImage;
out vec4 FragColor;
float sdBox4(vec2 p, vec2 b, vec4 rtltrbrbl) {
  vec4 r4 = vec4(rtltrbrbl.z, rtltrbrbl.y, rtltrbrbl.w, rtltrbrbl.x);
  r4.xy = (p.x > 0.0) ? r4.xy : r4.zw;
  float r = (p.y > 0.0) ? r4.x : r4.y;
  r = min(r, min(b.x, b.y));
  vec2 q = abs(p) - b + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}
void main() {
  float d = sdBox4(vLocalPos, vHalfSize, vRadii);
  float aa = clamp(fwidth(d) * 0.45, 0.08, 0.50);
  float mask = 1.0 - smoothstep(-aa, aa, d);
  vec4 tex = texture(uImage, vUv) * vTint;
  if (tex.a * mask <= 0.001) discard;
  FragColor = vec4(tex.rgb, tex.a * mask);
}
"""

  TextVertSrc* = """
#version 330 core
layout(location = 0) in vec2 aPos;
layout(location = 1) in vec2 aUv;
layout(location = 2) in vec4 aColor;
uniform vec2 uViewportSize;
out vec2 vUv;
out vec4 vColor;
void main() {
  vec2 ndc = (aPos / uViewportSize) * 2.0 - 1.0;
  gl_Position = vec4(ndc.x, -ndc.y, 0.0, 1.0);
  vUv = aUv; vColor = aColor;
}
"""

  TextFragSrc* = """
#version 330 core
in vec2 vUv;
in vec4 vColor;
uniform sampler2D uAtlas;
out vec4 FragColor;
void main() {
  float rawCov = texture(uAtlas, vUv).r;
  if (rawCov <= 0.002) discard;
  float coverage = pow(rawCov, 0.96);
  FragColor = vec4(vColor.rgb, vColor.a * coverage);
}
"""

  PathVertSrc* = """
#version 330 core
layout(location = 0) in vec2 aPos;
layout(location = 1) in vec4 aColor;
uniform vec2 uViewportSize;
out vec4 vColor;
void main() {
  vec2 ndc = (aPos / uViewportSize) * 2.0 - 1.0;
  gl_Position = vec4(ndc.x, -ndc.y, 0.0, 1.0);
  vColor = aColor;
}
"""

  PathFragSrc* = """
#version 330 core
in vec4 vColor;
out vec4 FragColor;
void main() {
  if (vColor.a <= 0.001) discard;
  FragColor = vColor;
}
"""
