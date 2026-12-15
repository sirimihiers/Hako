class AppBuildInfo {
  static const channel =
      String.fromEnvironment('HAKO_CHANNEL', defaultValue: 'dev');
  static const versionLabel = String.fromEnvironment('HAKO_VERSION_LABEL');

  static String get channelLabel => switch (channel) {
        'preview' => '预览版',
        'release' => '正式版',
        _ => '开发版',
      };
}
