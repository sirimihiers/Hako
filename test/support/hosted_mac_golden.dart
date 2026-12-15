import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

/// Enables a bounded rendering allowance only for suites with reproduced
/// rounding differences on GitHub's macOS runner. Local comparisons stay exact.
void useHostedMacGoldenComparator() {
  if (!Platform.isMacOS || Platform.environment['GITHUB_ACTIONS'] != 'true') {
    return;
  }

  final original = goldenFileComparator;
  if (original is! LocalFileComparator) return;
  setUp(() {
    goldenFileComparator = _HostedMacGoldenComparator(
      original.basedir.resolve('_golden_test.dart'),
    );
  });
  tearDown(() {
    goldenFileComparator = original;
  });
}

class _HostedMacGoldenComparator extends LocalFileComparator {
  _HostedMacGoldenComparator(super.testFile);

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final actual = await _decode(imageBytes);
    try {
      final expected =
          await _decode(Uint8List.fromList(await getGoldenBytes(golden)));
      try {
        if (actual.width == expected.width &&
            actual.height == expected.height) {
          final actualBytes = await _rgba(actual);
          final expectedBytes = await _rgba(expected);
          if (withinMacGoldenAllowance(actualBytes, expectedBytes)) return true;
        }
      } finally {
        expected.dispose();
      }
    } finally {
      actual.dispose();
    }
    return super.compare(imageBytes, golden);
  }
}

Future<ui.Image> _decode(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<Uint8List> _rgba(ui.Image image) async {
  final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  return rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes);
}

bool withinMacGoldenAllowance(Uint8List actual, Uint8List expected) {
  if (actual.length != expected.length || actual.length % 4 != 0) return false;

  var changed = 0;
  for (var i = 0; i < actual.length; i += 4) {
    if (actual[i + 3] != expected[i + 3]) return false;
    var unequal = false;
    for (var channel = i; channel < i + 3; channel++) {
      final delta = (actual[channel] - expected[channel]).abs();
      if (delta > 7) return false;
      unequal |= delta != 0;
    }
    if (unequal) {
      changed++;
      if (changed > 48 || changed * 4 * 5000 > actual.length) return false;
    }
  }
  return true;
}
