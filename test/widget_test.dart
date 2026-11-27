import 'package:flutter_test/flutter_test.dart';
import 'package:lab13/main.dart';

void main() {
  test('Diary entries preserve photo metadata across JSON saves', () {
    final entry = DiaryEntry(
      photo: 'photo.jpg',
      caption: 'Campus',
      time: DateTime.utc(2026, 11, 27, 12, 30),
      latitude: 43.25,
      longitude: 76.95,
      accuracy: 5,
      altitude: 800,
    );

    final restored = DiaryEntry.fromJson(entry.toJson());

    expect(restored.toJson(), entry.toJson());
  });
}
