/// Accessibility names of the interview controls (screen readers, UI
/// automation, tests). Never rendered: every control is an icon (textgate).
library;

const _names = {
  'interview-toggle': 'Job interview',
  'interview-test-at': 'Test date and time',
  'interview-trip-add': 'Add a trip',
  'interview-no-trip': 'No trips',
  'interview-trip-yes': 'Yes, a trip',
  'interview-trip-no': 'No trip',
  'interview-confirm': 'Confirm',
  'interview-redo': 'Pick the time again',
  'interview-score-ok': 'Save the score',
  'interview-ms-rules': 'Rules screenshot',
  'interview-ms-trip': 'Trip question',
  'interview-ms-phone': 'Phone preparation',
  'interview-ms-clock': "Today's minutes",
  'interview-ms-mock': 'Timed mock test',
  'interview-ms-slot': 'Test slot',
};

/// The plain-language name of the control with widget key [key].
String a11y(String key) => _names[key]!;
