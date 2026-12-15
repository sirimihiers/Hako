import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'x_public_post_preview.dart';
import 'x_public_preview_dialog.dart';

/// A public-link entry independent of the browser and its stored sessions.
/// A client is created only after the person submits a valid post link.
Future<void> showXPublicPreviewEntry(
  BuildContext context, {
  Future<XPublicPostPreview> Function(XPublicPostLink)? load,
}) async {
  final post = await showDialog<XPublicPostLink>(
    context: context,
    builder: (_) => const _PostLinkDialog(),
  );
  if (post == null || !context.mounted) return;
  final client = load == null ? http.Client() : null;
  try {
    await showDialog<void>(
      context: context,
      builder: (_) => XPublicPreviewDialog(
        post: post,
        load: load ?? XPublicPostPreviewClient(client!).fetch,
        hasUnderlyingPost: false,
      ),
    );
  } finally {
    client?.close();
  }
}

class _PostLinkDialog extends StatefulWidget {
  const _PostLinkDialog();

  @override
  State<_PostLinkDialog> createState() => _PostLinkDialogState();
}

class _PostLinkDialogState extends State<_PostLinkDialog> {
  final _form = GlobalKey<FormState>();
  final _address = TextEditingController();
  bool _submitted = false;

  void _preview() {
    if (_submitted || _form.currentState?.validate() != true) return;
    final post = XPublicPostLink.parse(_address.text);
    if (post == null) return;
    _submitted = true;
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(post);
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('预览 X 帖子'),
        scrollable: true,
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('粘贴一条公开帖子的链接。不需要登录 X。'),
              const SizedBox(height: 12),
              TextFormField(
                controller: _address,
                decoration: const InputDecoration(labelText: '帖子链接'),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                autocorrect: false,
                enableSuggestions: false,
                minLines: 1,
                maxLines: 3,
                validator: (text) => XPublicPostLink.parse(text ?? '') == null
                    ? '请输入以 https:// 开头的 X 单帖链接。'
                    : null,
                onFieldSubmitted: (_) => _preview(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(onPressed: _preview, child: const Text('预览')),
        ],
      );
}
