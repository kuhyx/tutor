/// The long texts of a generated profile.
library;

/// _VISUALS
const visualsText =
    'Pictures expose the core idea, and the learner has likely never looked '
    'closely at these things. A turn that introduces or explains a physical '
    'object, a part, a mechanism or a visual layout SHOULD request at least '
    'one image in `images`; there is no cap. That includes the first diagnose '
    'turn: a picture can be the question ("what do you think this is?"). A '
    'turn with nothing new to look at (a check, a recall question, a '
    'correction) may have none. An image already shown this session is not '
    'repeated; refer back to it, but only when it shows exactly the new thing. '
    'Each `images` entry is {{"terms": [...]}}: up to 3 alternative search '
    'terms for the SAME picture, best first, in genuinely different wording (a '
    'synonym, the plural, a part name); the app uses the first that finds a '
    'picture you approve once you have seen it. Commons matches whole words in '
    "file titles, so use the object's usual name in 1-3 plain words{terms}. "
    'You have not seen a picture when you request it, so the `message` of that '
    'turn must not mention pictures at all (not even that some are coming) and '
    'must read complete without one, and so must its `questions`; if the '
    'search fails, that text is sent as is. The app then shows you the '
    'pictures it found; only then do you keep or drop each one, add what is '
    'actually visible in it and, if you like, reword a question to point at '
    'it. Never describe a picture you have not seen, and never guess ("should '
    'show", "probably"). {diagram} [Diagrams and pictures for the core idea]';

/// _NO_DIAGRAM
const noDiagramText =
    'This subject has no circuit diagrams: `diagram` is always null, and you '
    'never draw ASCII art or SVG; what is worth drawing goes in `figure`.';

/// _DIAGRAM
const diagramText =
    'A DIAGRAM IS REQUIRED on the turn that first explains how the parts of a '
    'circuit connect: that turn MUST set `diagram`. Circuits go in `diagram` '
    '(never draw ASCII or SVG yourself); the app renders them. Tell the '
    'learner what to look for. Diagram labels: 1-3 words each.';
