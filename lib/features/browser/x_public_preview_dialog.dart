import 'package:material_ui/material_ui.dart';

import 'x_public_post_preview.dart';

class XPublicPreviewDialog extends StatefulWidget {
  const XPublicPreviewDialog({
    super.key,
    required this.post,
    required this.load,
    this.hasUnderlyingPost = true,
  });
  final XPublicPostLink post;
  final bool hasUnderlyingPost;
  final Future<XPublicPostPreview> Function(XPublicPostLink) load;

  @override
  State<XPublicPreviewDialog> createState() => _XPublicPreviewDialogState();
}

class _XPublicPreviewDialogState extends State<XPublicPreviewDialog> {
  late Future<XPublicPostPreview> _result;

  @override
  void initState() {
    super.initState();
    _result = widget.load(widget.post);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<XPublicPostPreview>(
        future: _result,
        builder: (context, state) {
          final loading = state.connectionState != ConnectionState.done;
          final preview = loading ? null : state.data;
          final reason = state.error;
          return AlertDialog(
            title: const Text('X 帖子预览'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (loading)
                    const LinearProgressIndicator()
                  else if (preview != null) ...[
                    SelectableText(preview.author),
                    const SizedBox(height: 8),
                    SelectableText(preview.link.url.toString()),
                    const SizedBox(height: 8),
                    const Text('图片和视频在原帖查看。'),
                  ] else
                    Text(switch (reason) {
                      XPublicPreviewException(
                        reason: XPublicPreviewFailure.unavailable
                      ) =>
                        widget.hasUnderlyingPost
                            ? '这条帖子无法公开预览，可以返回原帖查看。'
                            : '这条帖子无法公开预览。',
                      XPublicPreviewException(
                        reason: XPublicPreviewFailure.rateLimited
                      ) =>
                        'X 暂时限制预览，请稍后再试。',
                      _ => '没能加载预览，可以重试。',
                    }),
                ],
              ),
            ),
            actions: [
              if (!loading &&
                  preview == null &&
                  !(reason is XPublicPreviewException &&
                      (reason.reason == XPublicPreviewFailure.unavailable ||
                          reason.reason == XPublicPreviewFailure.rateLimited)))
                TextButton(
                  onPressed: () =>
                      setState(() => _result = widget.load(widget.post)),
                  child: const Text('重试'),
                ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(widget.hasUnderlyingPost ? '返回原帖' : '关闭'),
              ),
            ],
          );
        },
      );
}
