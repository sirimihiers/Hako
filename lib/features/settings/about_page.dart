import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../design_system/tokens/hako_colors.dart';
import '../../shared/app_build_info.dart';
import '../saved/data/saved_repository.dart';
import 'widgets/settings_components.dart';

/// Reads the installed package only when this route is opened. Never opens a
/// separate database just to show the current schema.
class HakoAboutPage extends StatefulWidget {
  const HakoAboutPage({
    super.key,
    required this.repository,
    this.readPackageInfo,
  });

  final Future<SavedRepository> repository;
  final Future<PackageInfo> Function()? readPackageInfo;

  @override
  State<HakoAboutPage> createState() => _HakoAboutPageState();
}

class _HakoAboutPageState extends State<HakoAboutPage> {
  late final _package = Future<PackageInfo>.sync(
    widget.readPackageInfo ?? () => PackageInfo.fromPlatform(),
  );
  late final _schema =
      widget.repository.then((repo) => repo.database.schemaVersion);

  String get _platform => kIsWeb
      ? 'Web'
      : switch (defaultTargetPlatform) {
          TargetPlatform.android => 'Android',
          TargetPlatform.iOS => 'iOS',
          TargetPlatform.macOS => 'macOS',
          TargetPlatform.windows => 'Windows',
          TargetPlatform.linux => 'Linux',
          TargetPlatform.fuchsia => 'Fuchsia',
        };

  String _version(AsyncSnapshot<PackageInfo> snapshot) {
    if (snapshot.connectionState != ConnectionState.done) return '读取中';
    final version = snapshot.data?.version.trim() ?? '';
    final build = snapshot.data?.buildNumber.trim() ?? '';
    if (version.isEmpty) return '版本未提供';
    return build.isEmpty || build == version ? version : '$version ($build)';
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<PackageInfo>(
        future: _package,
        builder: (context, snapshot) {
          final version = _version(snapshot);
          return SettingsSubpage(
            title: '关于 Hako',
            word: 'HAKO',
            subtitle: 'ABOUT',
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Identity(version: version),
                    const SizedBox(height: 20),
                    SettingsCard(
                      code: 'Build.',
                      title: '版本信息',
                      children: settingsDividedRows([
                        SettingsReadout(
                          icon: Icons.devices_outlined,
                          title: '运行平台',
                          reading: _platform,
                        ),
                        SettingsReadout(
                          icon: Icons.layers_outlined,
                          title: '构建渠道',
                          subtitle: AppBuildInfo.versionLabel,
                          reading: AppBuildInfo.channelLabel,
                        ),
                        FutureBuilder<int>(
                          future: _schema,
                          builder: (_, value) => SettingsReadout(
                            icon: Icons.storage_outlined,
                            title: '数据库 Schema',
                            reading: value.hasError
                                ? '无法读取'
                                : value.data?.toString() ?? '读取中',
                          ),
                        ),
                        SettingsRow(
                          icon: Icons.article_outlined,
                          title: '第三方许可',
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => showLicensePage(
                            context: context,
                            applicationName: 'Hako',
                            applicationVersion: version,
                            applicationIcon: const _AppIcon(),
                            applicationLegalese: '以下为第三方依赖的许可信息。',
                          ),
                        ),
                      ]),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      );
}

class _Identity extends StatelessWidget {
  const _Identity({required this.version});
  final String version;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        const SizedBox(height: 10),
        const _AppIcon(),
        const SizedBox(height: 10),
        Text('Hako',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            )),
        const SizedBox(height: 6),
        DecoratedBox(
          decoration: BoxDecoration(
            color: channelAccent.withValues(alpha: .11),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: Text(
              '$version · ${AppBuildInfo.channelLabel}',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.brightness == Brightness.dark
                    ? HakoColors.accentLight
                    : HakoColors.accentTextOnLight,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '收藏保存在本机\n按需下载原图\n不提供分享功能',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.6,
          ),
        ),
      ],
    );
  }
}

class _AppIcon extends StatelessWidget {
  const _AppIcon();

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Image.asset(
          'assets/icon/hako_icon.png',
          width: 64,
          height: 64,
          cacheWidth: 192,
          excludeFromSemantics: true,
        ),
      );
}
