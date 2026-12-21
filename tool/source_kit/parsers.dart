import 'package:hako/features/discover/data/plugins/contracts/source_contract.dart';
import 'package:hako/features/discover/data/plugins/normalize/plugin_row.dart';

import '../../sources/exhentai/adapter.dart' as exhentai;
import '../../sources/iwara/adapter.dart' as iwara;

/// Only reviewed, compiled Dart parsers can run. Never load code from a manifest.
const parsers = <String, RuleResult Function(PluginResponse)>{
  'iwara': iwara.parse,
  'exhentai': exhentai.parse,
};
