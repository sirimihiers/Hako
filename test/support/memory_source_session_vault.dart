import 'package:hako/features/discover/data/source_session_vault.dart';

class MemorySourceSessionVault implements SourceSessionVault {
  SourceSessions? value;
  final writes = <SourceSessions>[];
  bool failRead = false;
  bool failWrite = false;
  Future<void> Function()? beforeRead;

  @override
  Future<SourceSessions?> read() async {
    await beforeRead?.call();
    if (failRead) throw StateError('Test vault read failed');
    return value;
  }

  @override
  Future<void> write(SourceSessions sessions) async {
    if (failWrite) throw StateError('Test vault write failed');
    writes.add(sessions);
    value = sessions;
  }
}
