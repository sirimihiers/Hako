import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

final _handle = RegExp(r'^[A-Za-z0-9_]{1,15}$');
final _id = RegExp(r'^[1-9][0-9]{0,19}$');
final _listSlug = RegExp(r'^[A-Za-z0-9_-]{1,100}$');

Uri? xPublicAuthorLink(String input, {bool media = false}) {
  final value = input.trim();
  final handle = value.startsWith('@') ? value.substring(1) : value;
  if (!_handle.hasMatch(handle)) return null;
  const reserved = {
    'home',
    'i',
    'explore',
    'notifications',
    'messages',
    'settings',
    'search',
    'login',
    'logout',
    'compose',
    'intent',
    'bookmarks',
    'account',
    'signup',
    'share',
    'tos',
    'privacy',
  };
  if (reserved.contains(handle.toLowerCase())) return null;
  return Uri.https('x.com', '/$handle${media ? '/media' : ''}');
}

Uri? xPublicListLink(String input) {
  final raw = input.trim();
  final authority = RegExp(r'^https://((?:www[.])?(?:x|twitter)[.]com)/',
      caseSensitive: false);
  if (!authority.hasMatch(raw)) return null;
  final url = Uri.tryParse(raw);
  if (url == null ||
      url.scheme != 'https' ||
      !const {
        'x.com',
        'www.x.com',
        'twitter.com',
        'www.twitter.com',
      }.contains(url.host.toLowerCase()) ||
      url.authority.toLowerCase() != url.host.toLowerCase() ||
      url.hasPort) {
    return null;
  }
  final parts = url.pathSegments;
  if (parts.length != 3 || parts[1] != 'lists') return null;
  if (parts[0] == 'i') {
    if (!_id.hasMatch(parts[2])) return null;
  } else if (xPublicAuthorLink(parts[0]) == null ||
      !_handle.hasMatch(parts[0]) ||
      !_listSlug.hasMatch(parts[2])) {
    return null;
  }
  // Never ship tracking parameters or fragments from pasted links.
  return Uri.https('x.com', '/${parts.join('/')}');
}

typedef XPublicLinkOpener = Future<bool> Function(Uri url);

Future<bool> _openXPublicLink(Uri url) async {
  const channel = MethodChannel('hako/x_public_links');
  return await channel.invokeMethod<bool>('open', url.toString()) ?? false;
}

/// External navigation only. No feeds, embeds, session injection or downloads.
class XPublicLinksSection extends StatefulWidget {
  const XPublicLinksSection({super.key, this.openLink = _openXPublicLink});

  final XPublicLinkOpener openLink;

  @override
  State<XPublicLinksSection> createState() => _XPublicLinksSectionState();
}

class _XPublicLinksSectionState extends State<XPublicLinksSection> {
  final _author = TextEditingController();
  final _list = TextEditingController();
  String? _authorError;
  String? _listError;
  bool _opening = false;

  @override
  void dispose() {
    _author.dispose();
    _list.dispose();
    super.dispose();
  }

  Future<void> _open(Uri? link, {bool isList = false}) async {
    if (_opening) return;
    void setError(String? value) {
      setState(() {
        if (isList) {
          _listError = value;
        } else {
          _authorError = value;
        }
      });
    }

    if (link == null) {
      setError(isList ? '请输入 X 的公开列表链接' : '请输入有效的 X 用户名，例如 @X');
      return;
    }
    setError(null);
    setState(() => _opening = true);
    var opened = false;
    try {
      opened = await widget.openLink(link);
    } on PlatformException {
      // The error intentionally excludes the pasted address.
    } on MissingPluginException {
      // No external navigation bridge on this platform.
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        if (!opened) setError('无法打开 X，请检查系统是否有浏览器');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('X 公开内容'),
          const Text('在 X 打开，不导入 Hako。列表权限和登录由 X 处理。'),
          TextField(
            controller: _author,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: '作者用户名',
              errorText: _authorError,
            ),
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: _opening
                    ? null
                    : () => _open(xPublicAuthorLink(_author.text)),
                child: const Text('在 X 打开作者动态'),
              ),
              TextButton(
                onPressed: _opening
                    ? null
                    : () => _open(xPublicAuthorLink(_author.text, media: true)),
                child: const Text('在 X 打开作者媒体'),
              ),
            ],
          ),
          TextField(
            controller: _list,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            decoration:
                InputDecoration(labelText: '公开列表链接', errorText: _listError),
          ),
          TextButton(
            onPressed: _opening
                ? null
                : () => _open(xPublicListLink(_list.text), isList: true),
            child: const Text('在 X 打开列表'),
          ),
        ],
      );
}
