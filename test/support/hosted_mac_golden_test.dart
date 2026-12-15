import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'hosted_mac_golden.dart';

void main() {
  const pixels = 430 * 790;

  test('only sparse low-amplitude differences are accepted', () {
    final baseline = Uint8List(pixels * 4);
    final actual = Uint8List.fromList(baseline);
    for (var pixel = 0; pixel < 48; pixel++) {
      actual[pixel * 4] = 7;
    }
    expect(withinMacGoldenAllowance(actual, baseline), isTrue);
    actual[48 * 4] = 1;
    expect(withinMacGoldenAllowance(actual, baseline), isFalse);
  });

  test('large color or alpha changes still fail', () {
    final baseline = Uint8List(5000 * 4);
    final actual = Uint8List.fromList(baseline);
    actual[0] = 8;
    expect(withinMacGoldenAllowance(actual, baseline), isFalse);
    actual[0] = 0;
    actual[3] = 1;
    expect(withinMacGoldenAllowance(actual, baseline), isFalse);
  });

  test('dimension mismatches and dense small images still fail', () {
    expect(
      withinMacGoldenAllowance(Uint8List(4), Uint8List(8)),
      isFalse,
    );
    expect(
      withinMacGoldenAllowance(Uint8List.fromList([1, 0, 0, 0]), Uint8List(4)),
      isFalse,
    );
  });
}
