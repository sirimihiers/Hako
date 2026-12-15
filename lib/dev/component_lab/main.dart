import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'component_lab.dart';

void main() {
  if (!kDebugMode) {
    throw UnsupportedError('Hako Component Lab is debug-only.');
  }
  runApp(const HakoComponentLab());
}
