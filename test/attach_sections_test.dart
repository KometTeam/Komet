import 'package:flutter_test/flutter_test.dart';
import 'package:komet/frontend/widgets/attachment/attachment_sheet.dart';

void main() {
  test('a chat gets every section it can send', () {
    expect(
      attachSections(file: true, location: true, poll: true, contact: true),
      AttachSection.values,
    );
  });

  test('a story offers only the gallery', () {
    expect(
      attachSections(file: false, location: false, poll: false, contact: false),
      [AttachSection.gallery],
    );
  });

  test('a section without an action is left out', () {
    expect(
      attachSections(file: true, location: false, poll: true, contact: false),
      [AttachSection.gallery, AttachSection.file, AttachSection.poll],
    );
  });
}
