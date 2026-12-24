/// The start page and the app show one wait: the page counts the app's steps
/// as still to come, the app counts the page's as done.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/ui/page_load.dart';
import 'package:tutor/util/load_steps.dart';

void main() {
  test("the page knows how many steps the app's first wait has", () {
    final page = File('web/index.html').readAsStringSync();
    final told = RegExp(r'var app = (\d+);').allMatches(page).single[1];
    expect(told, '${LoadTrack(Steps.first).total}');
  });

  test('off the web no page came before the app', () {
    expect(pageLoad(), (steps: 0, since: null));
  });
}
