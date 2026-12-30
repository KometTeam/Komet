import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/media/gallery_source.dart';

void main() {
  final first = GalleryItem.fromFile(File('/synthetic/first.jpg'));
  final second = GalleryItem.fromFile(File('/synthetic/second.jpg'));
  final third = GalleryItem.fromFile(File('/synthetic/third.jpg'));
  final gallery = [third, second, first];

  test('picked photos keep the order they were tapped in', () {
    final picked = inSelectionOrder({first.id, second.id, third.id}, gallery);
    expect(picked, [first, second, third]);
  });

  test('a photo no longer in the gallery is skipped', () {
    final picked = inSelectionOrder({'/synthetic/gone.jpg', second.id}, gallery);
    expect(picked, [second]);
  });

  test('nothing selected gives nothing', () {
    expect(inSelectionOrder(const <String>{}, gallery), isEmpty);
  });
}
