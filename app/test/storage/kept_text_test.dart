import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/storage/kept_text.dart';
import 'package:tutor/storage/kv_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemoryKv kv;
  late TextEditingController box;
  late KeptText kept;
  setUp(() {
    kv = MemoryKv();
    box = TextEditingController();
    kept = KeptText(kv, box);
  });
  tearDown(() {
    kept.close();
    box.dispose();
  });

  test('typed text is kept per task and comes back', () async {
    box.text = 'before a task is open';
    expect(kv.data, isEmpty);
    box.clear();
    await kept.open('a');
    box.text = 'step 1';
    kept.leave();
    expect(box.text, '');
    expect(kv.data, {'a': 'step 1'});
    await kept.open('b');
    expect(box.text, '');
    kept.leave();
    await kept.open('a');
    expect(box.text, 'step 1');
    box.clear(); // deleted by hand: nothing to keep
    expect(kv.data, isEmpty);
  });

  test('a sent answer stays kept until the reply', () async {
    await kept.open('a');
    box.text = 'done';
    kept.send();
    expect(box.text, '');
    expect(kv.data, {'a': 'done'});
    kept.settle();
    expect(kv.data, isEmpty);
    box.text = 'one';
    kept.send();
    box.text = 'two'; // typed while the tutor thinks
    kept.settle();
    expect(kv.data, {'a': 'two'});
  });

  test('text the server already has is not kept', () async {
    await kept.open('code', base: 'print(1)');
    expect(box.text, 'print(1)');
    expect(kv.data, isEmpty);
    box.text = 'print(2)';
    expect(kv.data, {'code': 'print(2)'});
    kept.settle('print(2)');
    expect(kv.data, isEmpty);
    kv.data['a'] = 'sent';
    kept.leave();
    await kept.open('a', isSent: (text) => text == 'sent');
    expect(box.text, '');
    expect(kv.data, isEmpty);
  });

  test('typing during the load is added; a quick switch wins', () async {
    kv.data.addAll({'a': 'old', 'b': 'other'});
    box.text = 'new';
    await kept.open('a');
    expect(box.text, 'old\n\nnew');
    expect(kv.data['a'], 'old\n\nnew');
    kept.leave();
    final slow = kept.open('a');
    await kept.open('b');
    await slow;
    expect(box.text, 'other');
    expect(kv.data['a'], 'old\n\nnew');
  });

  test('a thread holds an answer alone or with its attachment', () {
    final thread = [
      (mine: true, md: 'Yes.', grid: null),
      (mine: true, md: 'See this\n\n`app:a.dart`', grid: null),
      (mine: false, md: 'No.', grid: null),
      (mine: true, md: null, grid: null),
    ];
    expect(sentIn(thread, ' Yes. '), isTrue);
    expect(sentIn(thread, 'See this'), isTrue);
    expect(sentIn(thread, 'See'), isFalse);
    expect(sentIn(thread, 'No.'), isFalse);
  });
}
