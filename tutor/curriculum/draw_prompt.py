# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""What ``draw-cards`` tells the model: a diagram, or a real render.

kuhy, 2026-12-29: "I see no glsl shader renders, I see no legendary red ball a
difference between path tracing ray tracing rendered". So a card about
rendering gets the rendered picture itself, and :data:`SCENE` is the worked
example: the same red ball ray traced and path traced, side by side.
"""

from __future__ import annotations

from typing import Final

from tutor import card_visual
from tutor.prompt_rules_tail import FIGURE_SPEC, SHADER_SPEC

SCENE: Final = """\
// Left: ray traced, direct light only. Right: path traced, light bounces.
vec3 N, C;
float seed = 0.0;
float rnd() {
  seed += 1.0;
  vec3 p = fract(vec3(gl_FragCoord.xy, seed) * vec3(0.1031, 0.103, 0.0973));
  p += dot(p, p.yzx + 33.33);
  return fract((p.x + p.y) * p.z);
}
// Nearest hit of the ray o + t * d: its t, and the normal N and color C there.
float hit(vec3 o, vec3 d) {
  float t = 1e4, h, b = dot(o, d), q = b * b - dot(o, o) + 1.0;
  if (q > 0.0) {
    h = -b - sqrt(q);
    if (h > 0.001) { t = h; N = o + d * h; C = vec3(0.9, 0.04, 0.03); }
  }
  h = (-1.0 - o.y) / d.y;
  if (h > 0.001 && h < t) { t = h; N = vec3(0, 1, 0); C = vec3(0.8); }
  h = (-1.8 - o.z) / d.z;
  if (h > 0.001 && h < t) { t = h; N = vec3(0, 0, 1); C = vec3(0.15, 0.35, 0.95); }
  return t;
}
// Light from the lamp at l that reaches p, 0 in the shadow.
float lit(vec3 p, vec3 n, vec3 l) {
  vec3 d = l - p;
  float r = length(d);
  d /= r;
  if (dot(n, d) <= 0.0 || hit(p + n * 0.002, d) < r) return 0.0;
  return dot(n, d) * 12.0 / (r * r);
}
vec3 onBall() {
  float z = rnd() * 2.0 - 1.0, a = rnd() * 6.2832;
  return vec3(sqrt(1.0 - z * z) * vec2(cos(a), sin(a)), z);
}
void main() {
  vec2 st = gl_FragCoord.xy / u_resolution, m = u_mouse / u_resolution;
  vec3 lamp = vec3(m.x * 6.0 - 4.6, 1.6 + 2.6 * m.y, 2.2), sum = vec3(0);
  bool path = st.x > 0.5;
  vec2 s = vec2(fract(st.x * 2.0) - 0.5, st.y - 0.5);
  for (int i = 0; i < 96; i++) {
    vec2 j = s + vec2(rnd() * 2.0, rnd()) / u_resolution;
    vec3 o = vec3(0, 0.5, 5), d = normalize(vec3(j * vec2(0.56, 1.12) - vec2(0, 0.1), -1)), w = vec3(1);
    for (int b = 0; b < 4; b++) {
      float t = hit(o, d);
      if (t > 1e3) break;
      vec3 n = N, p = o + d * t;
      w *= C;
      sum += w * lit(p, n, path ? lamp + 0.5 * onBall() : lamp);
      if (!path) break;
      o = p + n * 0.002;
      d = normalize(n + 0.999 * onBall());
    }
  }
  vec3 c = pow(1.0 - exp(-1.4 * sum / 96.0), vec3(0.4545));
  gl_FragColor = vec4(abs(st.x - 0.5) < 0.004 ? vec3(1) : c, 1);
}
"""
SYSTEM: Final = f"""\
You draw for the study cards of one learner. Every card you are given gets one \
drawing that makes its answer click at a glance and stay in memory: a `figure` or a \
`shader` (exactly one of the two, the other null). There is always something to draw.

Which of the two:
- `shader` when the card is about pictures a computer makes or an eye sees: shaders, \
pixels, colour, light, shadow, 3D, triangles on a screen, ray tracing, path tracing, \
cameras, depth, normals, images. RENDER THE REAL THING: the canvas that the code of \
the card paints, the lit ball, the two methods side by side on the same scene. The \
learner is let down by a flat diagram of a ray tracer when a real one runs on their \
phone. Also for a function of two variables or a complex function, as a colour map.
- `figure` for everything else, and for a card of those topics whose answer is a word, \
a name, a count or an order that no rendered picture can show: the shape itself, the \
curve, the data before and after, the memory layout, the steps as boxes joined by \
arrows, two quantities side by side, a timeline.

What makes a drawing good:
- It shows THIS card's idea with concrete values, not a decoration or a logo.
- One idea, much empty space. It is read on a phone, about 320 px wide and 200 px high.
- Colour means something: one colour for the thing the card is about, grey for the rest.
- A slider or `u_mouse` only when dragging teaches the answer; the first picture \
already shows it.
- It is true: check each number and each direction against the card.

A `figure`:
- 3 to 14 items. Labels of 1-3 words, at most 8 of them, none on top of another \
or of a line, and none cut off at the edge: keep every label at least 15% of the \
width away from the left and right edge of the window. A `text` is centred on its \
point; a box is a "polygon" with `fill` and a "text" in its middle, wide enough for \
its words (a letter takes 2.5% of the window's width, and leave a letter free on \
each side).
- Boxes and steps: `axes` false. Graphs and charts: `axes` true, a window that just \
holds the data.
- At most {card_visual.MAX_BYTES["figure"]} bytes of JSON.

A `shader`:
- It has no letters, so the `title` says what each part of the picture is \
("Left: ... Right: ...").
- The canvas is a square of 256 x 256 pixels. Lines and dots are at least 0.01 of it \
wide, with soft edges.
- A 3D scene is really traced or marched, with a lamp, shading and a shadow. Cards of \
one topic share one scene, the red ball on a light floor before a blue wall, so that \
the learner sees only what differs. A ray, a normal or a camera that the card is about \
is drawn into the scene in yellow or white.
- Two things to compare stand side by side, split by a thin white line, with nothing \
else different between them.
- It runs on a phone: at most about 100 samples per pixel of a scene of three objects, \
and at most 16 when it uses `u_time`.
- This one shows how; take over what you need of it. "Left: ray traced, a hard black \
shadow. Right: path traced, light bounces into it. Drag to move the lamp."
{SCENE}
`side`: "back" (shown with the answer) nearly always. "front" only when the drawing \
poses the question and neither it, its labels nor its title give the answer away.
`title`: one or two short sentences saying what to see, plain text.

{FIGURE_SPEC}

{SHADER_SPEC}

Return one entry in `cards` for every card, with its `id`."""
