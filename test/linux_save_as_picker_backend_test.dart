import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Linux Save As uses the portal-backed file picker', () {
    final lock = File('pubspec.lock').readAsStringSync();
    final match = RegExp(
      r'^  file_picker:\n(?:.*\n)*?    version: "([0-9]+)\.',
      multiLine: true,
    ).firstMatch(lock);

    expect(match, isNotNull, reason: 'file_picker must be locked');
    final major = int.parse(match!.group(1)!);
    expect(
      major,
      greaterThanOrEqualTo(10),
      reason:
          'file_picker 8.x launches qarma/kdialog/zenity on Linux; '
          '10.x uses XDG Desktop Portal over D-Bus',
    );
  });
}
