# Your other apps can add a subject and show it

The agent of such an app makes a subject without your help.
It runs this on the PC, with the notes of its own repo:

```bash
~/src/tutor/.venv/bin/python -m tutor teach --app phd-roadmap --title gpu-mvs \
    --goal "Teach me each idea and why we use it." \
    --note ~/src/gpu-mvs/DOCS-design.md --approve
```

The tutor reads each note as if it were a web page.
So each card quotes your notes, and the notes stay on the PC.
A note needs 1500 signs of text or more.
You may also put `https://` links in the goal.
The command prints one line of JSON with the ID of the subject.
Exit 75 means that the plan still waits.
The agent then runs the same command again.
One `--title` makes one subject, so a second call makes no copy.

The other app then shows that subject as a page of its own.
It takes the `tutor` package from `app/` in this repo, at a tag:

```yaml
  tutor:
    git:
      url: https://github.com/kuhyx/tutor
      ref: v1.0.30
      path: app
```

```dart
import 'package:tutor/tutor.dart';

Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => TutorView(config: firebaseConfig, subject: 'gpu-mvs'),
  ),
);
```

`config` holds the `Firebase` keys that the other app has in its own build.
The page has its own top bar, so the app adds no bar.
The play button on the plan lets you learn the next part.
The back button on the plan takes you to that app.

The app can also show how much of the subject you know:

```dart
watchSubject(config: firebaseConfig, subject: 'gpu-mvs').listen((now) {
  print('${now.learned} of ${now.modules}, all of it: ${now.done}');
});
```

It gives the count at once and again after each change.
Only the tutor sets this count.
The tutor counts a part when you knew each of its cards.
The app gets no count before you sign in.
The tutor page asks you to sign in.
The app must call `watchSubject` again when you leave that page.
