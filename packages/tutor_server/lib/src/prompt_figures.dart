/// What the model is told about drawings and shaders.
library;

/// What the model writes for a drawing.
const figureSpec =
    '`figure` is a graph, a chart or a geometric drawing. `x` and `y` are '
    'the window, [min, max]. `axes`: true for graphs and charts, false for '
    'pure geometry. `equal`: true when lengths and angles must look right '
    '(circles, vectors, normals). `params`: up to 4 sliders the learner '
    'drags ({"name": "k", "label": "exponent", "min": 1, "max": 8, "value": '
    '2}); its name then works in every coordinate and expression. Use one '
    'whenever changing a value is what teaches. `items`, drawn in order, '
    'each with a `kind`, an optional `label` (1-4 words of plain text, no '
    'LaTeX), `color` (blue, red, green, orange, purple, teal, grey) and '
    '`dashed`: "plot" (`expr` of x, optional `from`, `to`), "path" (x = '
    '`expr`, y = `expr_y`, both of t, `from` 0 `to` 1), and by `at`, a list '
    'of [x, y]: "point" (1 or more), "line" (2 or more, joined), "arrow" '
    '([tail, head]), "polygon" (3 or more, `fill`), "circle" (its centre; '
    '`r`, `fill`), "angle" (3 points, the vertex second), "text" (one; its '
    '`label`), "bar" ([position, height]; one item per labelled bar). A '
    'coordinate is a number or an expression as text. Expressions have + - '
    "* / ^, pi, e and GLSL's functions (sin, sqrt, pow, mix, clamp, "
    'smoothstep, fract ...). Leave out the fields a kind does not use. '
    'Example, the normal of a curve: {"title": "The normal stands straight '
    'on the curve", "x": [-3, 4], "y": [-1, 4], "axes": false, "equal": '
    'true, "params": [{"name": "a", "label": "point", "min": -2, "max": 2, '
    '"value": 1}], "items": [{"kind": "plot", "expr": "2 - x^2/4"}, '
    '{"kind": "arrow", "at": [["a", "2 - a^2/4"], ["1.5*a", "3 - a^2/4"]], '
    '"color": "red", "label": "normal"}]}.';

/// What the model writes for a shader.
const shaderSpec =
    '`shader` is for what is computed per pixel: shaders and GLSL, colour, '
    'light, shadow, a 3D scene really ray traced or path traced, noise, '
    'patterns; else null. `source` is one whole GLSL ES 1.00 fragment '
    'shader with `void main()` that sets `gl_FragColor`, at most 4000 '
    'characters; it may use `u_resolution` (`vec2 st = gl_FragCoord.xy / '
    'u_resolution;`) and, only if it moves, `u_time` (seconds). `u_mouse` '
    '(pixels like `gl_FragCoord`, the middle at first) follows the '
    "learner's finger or mouse: use it when dragging an edge, a centre or a "
    'light teaches the answer. `title` says in a few words what it draws '
    'and, with `u_mouse`, what to drag.';
