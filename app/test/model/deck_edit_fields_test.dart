// DOCS-contract-deck-edits.md §1/§3: the card marks the structure ops leave
// (`prereq_for`, `requires_was`, `moved`) and their notice kinds.
import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/model/card.dart';
import 'package:tutor/model/codes.dart';
import 'package:tutor/ui/card_state.dart';

const Map<String, Object> _base = {
  'module': 'm',
  'order': 1,
  'front': 'Q?',
  'back': 'A.',
  'source': 'https://example.com',
  'excerpt': 'some verbatim words from the source page',
  'rev': 1,
  'origin': 'edited',
};

StudyCard _card(Map<String, Object?> tutor, {bool suspended = false}) =>
    StudyCard.fromJson({..._base, 'tutor': tutor, 'suspended': suspended});

void main() {
  test('prereq_for names the card a prerequisite was made for', () {
    expect(_card({'added': 1, 'prereq_for': 'm-big'}).prereqFor, 'm-big');
    expect(_card({'added': 1, 'prereq_for': ''}).prereqFor, isNull);
    expect(_card({'added': 1}).prereqFor, isNull);
    expect(StudyCard.fromJson(_base).prereqFor, isNull);
  });

  test('a live moved or re-required card is restorable', () {
    final moved = _card({
      'moved': {'at': 1, 'module': 'm', 'order': 3, 'shifted': null},
    });
    final required = _card({
      'requires_was': {'at': 1, 'requires': <String>[]},
    });
    for (final c in [moved, required]) {
      expect(c.restructured, isTrue);
      expect(c.restorable, isTrue);
      expect(c.removedUnrecorded, isFalse);
      expect(cardStateWord(c, null), 'Moved by tutor');
      expect(restoreTip(c), "Undoes the tutor's move or prerequisite change");
    }
    // Suspended with the mark kept: the removal comes first.
    final gone = _card({
      'editor_removed': 2,
      'moved': {'at': 1, 'module': 'm', 'order': 3},
    }, suspended: true);
    expect(gone.restructured, isFalse);
    expect(cardStateWord(gone, null), 'Removed');
    expect(_card({}).restructured, isFalse);
  });

  test('the structure notice kinds parse', () {
    expect(NoticeKind.parse('prereq'), NoticeKind.prereq);
    expect(NoticeKind.parse('requires'), NoticeKind.requires);
    expect(NoticeKind.parse('moved'), NoticeKind.moved);
    expect(NoticeKind.parse('next'), NoticeKind.next);
  });
}
