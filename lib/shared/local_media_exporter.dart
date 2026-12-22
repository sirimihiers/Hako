import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'bounded_http.dart';
import 'media_headers.dart';

/// 本地相册/下载目录导出失败异常，文案可直接展示给用户。
class LocalMediaExportException implements Exception {
  const LocalMediaExportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 本地导出结果。
class LocalExportResult {
  const LocalExportResult({
    required this.savedToGallery,
    required this.message,
    this.savedPath,
  });

  /// 是否已写入系统相册（移动端为 true；桌面端回退到下载目录为 false）。
  final bool savedToGallery;

  /// 桌面端回退保存后的本地路径；移动端通常为空。
  final String? savedPath;

  /// 给用户的简短反馈文案。
  final String message;
}

typedef NetworkImageExportCallback = Future<LocalExportResult> Function(
  String url, {
  String? referer,
});

typedef LocalFileExportCallback = Future<LocalExportResult> Function(
  String filePath, {
  required bool isVideo,
  String? fileName,
});

/// 轻量原生本地媒体导出器：
/// - iOS / Android：通过 `MethodChannel('hako/local_media_export')` 调用系统相册 API；
/// - macOS / Windows / Linux：优雅回退复制到系统下载目录；
/// - 支持 [override] 或构造注入回调，方便测试隔离原生相册。
class LocalMediaExporter {
  LocalMediaExporter({
    MethodChannel? channel,
    this.onSaveNetworkImage,
    this.onSaveLocalFile,
    Future<Directory?> Function()? downloadsDirectoryProvider,
    bool? isMobileOverride,
  })  : _channel = channel ?? defaultChannel,
        _downloadsDirectoryProvider =
            downloadsDirectoryProvider ?? _defaultDownloadsDirectory,
        _isMobileOverride = isMobileOverride;

  static const String channelName = 'hako/local_media_export';
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  /// 单张网络图片导出上限 40 MB。
  static const int maxImageBytes = 40 * 1024 * 1024;

  static const Set<String> _imageExts = {
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
  };

  static final LocalMediaExporter _defaultInstance = LocalMediaExporter();

  /// 测试覆盖钩子：非空时 [instance] 将返回该实例。
  static LocalMediaExporter? override;

  /// 当前生效的导出器实例。
  static LocalMediaExporter get instance => override ?? _defaultInstance;

  final MethodChannel _channel;
  final NetworkImageExportCallback? onSaveNetworkImage;
  final LocalFileExportCallback? onSaveLocalFile;
  final Future<Directory?> Function() _downloadsDirectoryProvider;
  final bool? _isMobileOverride;

  bool get _isMobile =>
      _isMobileOverride ?? (Platform.isIOS || Platform.isAndroid);

  /// 下载网络图片到临时文件并写入系统相册（桌面端写入下载目录），完成后清理临时文件。
  Future<LocalExportResult> saveNetworkImageToGallery(
    String url, {
    String? referer,
    http.Client? client,
    void Function()? checkAccess,
  }) async {
    checkAccess?.call();
    final custom = onSaveNetworkImage;
    if (custom != null) {
      return custom(url, referer: referer);
    }

    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const LocalMediaExportException('图片地址无效，无法导出。');
    }

    final effectiveClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final request = http.Request('GET', uri)
        ..headers.addAll(networkMediaHeaders(mediaUrl: url, pageUrl: referer));
      final http.StreamedResponse response;
      try {
        response = await sendWithTimeout(
          effectiveClient,
          request,
          timeout: const Duration(seconds: 30),
        );
      } on TimeoutException {
        throw const LocalMediaExportException('下载超时，请稍后重试。');
      } catch (_) {
        throw const LocalMediaExportException('下载失败，请检查网络后重试。');
      }

      if (response.statusCode != 200) {
        discardHttpResponse(response);
        throw LocalMediaExportException('下载失败（HTTP ${response.statusCode}）');
      }

      final contentType = _contentTypeOf(response.headers).toLowerCase();
      final lowerPath = uri.path.toLowerCase();
      final isOctetImage = contentType.startsWith('application/octet-stream') &&
          _imageExts.any(lowerPath.endsWith);
      if (contentType.isNotEmpty &&
          !contentType.startsWith('image/') &&
          !isOctetImage) {
        discardHttpResponse(response);
        throw const LocalMediaExportException('返回的不是图片文件。');
      }

      final Uint8List bytes;
      try {
        bytes = await readBoundedHttpBytes(
          response,
          maxBytes: maxImageBytes,
          chunkTimeout: const Duration(seconds: 30),
        );
      } on HttpBodyTooLargeException {
        throw const LocalMediaExportException('图片超过 40 MB，已取消导出。');
      } on TimeoutException {
        throw const LocalMediaExportException('下载超时，请稍后重试。');
      } catch (_) {
        throw const LocalMediaExportException('下载失败，请稍后重试。');
      }

      return await _exportBytes(
        bytes,
        _deriveFileName(uri, contentType),
        checkAccess: checkAccess,
      );
    } finally {
      if (ownsClient) effectiveClient.close();
    }
  }

  /// The caller has fetched these bytes with its own restricted transport.
  Future<LocalExportResult> saveImageBytesToGallery(Uint8List bytes,
      {required void Function() checkAccess}) {
    final extension = rasterExtension(bytes);
    if (extension == null) throw const LocalMediaExportException('图片格式不受支持。');
    return _exportBytes(
        bytes, 'hako_${DateTime.now().microsecondsSinceEpoch}.$extension',
        checkAccess: checkAccess);
  }

  static String? rasterExtension(Uint8List bytes) {
    bool matches(int offset, List<int> prefix) {
      if (bytes.length < offset + prefix.length) return false;
      for (var i = 0; i < prefix.length; i++) {
        if (bytes[offset + i] != prefix[i]) return false;
      }
      return true;
    }

    if (matches(0, const [0xff, 0xd8, 0xff])) return 'jpg';
    if (matches(0, const [137, 80, 78, 71, 13, 10, 26, 10])) return 'png';
    if (matches(0, 'GIF89a'.codeUnits) || matches(0, 'GIF87a'.codeUnits)) {
      return 'gif';
    }
    if (matches(0, 'RIFF'.codeUnits) && matches(8, 'WEBP'.codeUnits)) {
      return 'webp';
    }
    if (matches(4, 'ftypavif'.codeUnits) || matches(4, 'ftypavis'.codeUnits)) {
      return 'avif';
    }
    return null;
  }

  Future<LocalExportResult> _exportBytes(Uint8List bytes, String fileName,
      {void Function()? checkAccess}) async {
    if (bytes.isEmpty) {
      throw const LocalMediaExportException('下载的图片内容为空。');
    }
    if (bytes.length > maxImageBytes) {
      throw const LocalMediaExportException('图片超过 40 MB，已取消导出。');
    }
    Directory? tempDir;
    try {
      checkAccess?.call();
      tempDir = await Directory.systemTemp.createTemp('hako_export_');
      final tempFile = File(p.join(tempDir.path, fileName));
      await tempFile.writeAsBytes(bytes, flush: true);
      checkAccess?.call();
      return await saveLocalFileToGallery(tempFile.path,
          isVideo: false, fileName: fileName, checkAccess: checkAccess);
    } finally {
      if (tempDir != null && tempDir.existsSync()) {
        try {
          await tempDir.delete(recursive: true);
        } on FileSystemException {
          // 临时文件清理失败不影响已完成的导出结果。
        }
      }
    }
  }

  /// 将已存在的本地图片或视频文件导出到系统相册（桌面端复制到下载目录）。
  Future<LocalExportResult> saveLocalFileToGallery(
    String filePath, {
    required bool isVideo,
    String? fileName,
    void Function()? checkAccess,
  }) async {
    checkAccess?.call();
    final custom = onSaveLocalFile;
    if (custom != null) {
      return custom(filePath, isVideo: isVideo, fileName: fileName);
    }

    final file = File(filePath);
    if (!file.existsSync()) {
      throw const LocalMediaExportException('本地文件不存在，无法导出。');
    }

    final resolvedName = _normalizeFileName(
      fileName ?? p.basename(filePath),
      isVideo: isVideo,
    );

    if (!_isMobile) {
      return _exportToDesktopDownloads(file, resolvedName, checkAccess);
    }

    try {
      checkAccess?.call();
      await _channel.invokeMethod<dynamic>('saveToGallery', {
        'path': file.path,
        'isVideo': isVideo,
        'fileName': resolvedName,
      });
      return LocalExportResult(
        savedToGallery: true,
        message: isVideo ? '已保存视频到手机相册。' : '已保存图片到手机相册。',
      );
    } on PlatformException catch (error) {
      throw LocalMediaExportException(
        switch (error.code) {
          'PERMISSION_DENIED' => '没有相册写入权限',
          'FILE_NOT_FOUND' => '本地文件不存在，无法导出。',
          _ => '保存到相册失败，请稍后重试。',
        },
      );
    } on MissingPluginException {
      throw const LocalMediaExportException('当前平台暂不支持相册导出。');
    }
  }

  Future<LocalExportResult> _exportToDesktopDownloads(
    File source,
    String fileName,
    void Function()? checkAccess,
  ) async {
    final downloadsDir = await _downloadsDirectoryProvider();
    if (downloadsDir == null) {
      throw const LocalMediaExportException('无法定位系统下载目录。');
    }
    if (!downloadsDir.existsSync()) {
      await downloadsDir.create(recursive: true);
    }
    checkAccess?.call();
    final targetFile = _uniqueDestination(downloadsDir, fileName);
    await source.copy(targetFile.path);
    return LocalExportResult(
      savedToGallery: false,
      savedPath: targetFile.path,
      message: '已保存到下载目录：${targetFile.path}',
    );
  }

  static Future<Directory?> _defaultDownloadsDirectory() async {
    try {
      final dir = await getDownloadsDirectory();
      if (dir != null) return dir;
    } on MissingPluginException {
      // 测试环境或桌面插件未注册时回退到 HOME/Downloads。
    } on PlatformException {
      // 回退到环境变量目录。
    }
    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home != null && home.isNotEmpty) {
      return Directory(p.join(home, 'Downloads'));
    }
    return Directory.systemTemp;
  }

  static File _uniqueDestination(Directory dir, String fileName) {
    final base = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    var candidate = File(p.join(dir.path, fileName));
    var suffix = 1;
    while (candidate.existsSync()) {
      candidate = File(p.join(dir.path, '${base}_$suffix$ext'));
      suffix++;
    }
    return candidate;
  }

  static String _deriveFileName(Uri uri, String contentType) {
    final rawSegment =
        uri.pathSegments.isEmpty ? '' : uri.pathSegments.last.trim();
    final cleaned = rawSegment.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final existingExt = p.extension(cleaned).toLowerCase();
    final ext = _imageExts.contains(existingExt)
        ? existingExt
        : _extensionFromContentType(contentType);
    final stem = cleaned.isEmpty
        ? 'hako_${DateTime.now().millisecondsSinceEpoch}'
        : p.basenameWithoutExtension(cleaned);
    final safeStem =
        stem.isEmpty ? 'hako_${DateTime.now().millisecondsSinceEpoch}' : stem;
    return '$safeStem$ext';
  }

  static String _normalizeFileName(String raw, {required bool isVideo}) {
    final trimmed = raw.trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final fallbackExt = isVideo ? '.mp4' : '.jpg';
    if (trimmed.isEmpty) {
      return 'hako_${DateTime.now().millisecondsSinceEpoch}$fallbackExt';
    }
    final ext = p.extension(trimmed);
    if (ext.isEmpty) {
      return '$trimmed$fallbackExt';
    }
    return trimmed;
  }

  static String _extensionFromContentType(String contentType) {
    if (contentType.contains('png')) return '.png';
    if (contentType.contains('webp')) return '.webp';
    if (contentType.contains('gif')) return '.gif';
    return '.jpg';
  }

  static String _contentTypeOf(Map<String, String> headers) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'content-type') return entry.value;
    }
    return '';
  }
}
