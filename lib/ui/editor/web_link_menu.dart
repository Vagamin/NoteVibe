import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:url_launcher/url_launcher.dart';

Uri? editorWebLink(QuillController controller, {int? clickedOffset}) {
  final selection = controller.selection;
  final offset = clickedOffset ?? selection.start;
  final document = controller.document;
  if (offset >= 0 && offset < document.length) {
    final leaf = document.querySegmentLeafNode(offset).leaf;
    final value = leaf?.style.attributes[Attribute.link.key]?.value;
    if (value is String) return _webUri(value);
  }
  if (selection.isValid && !selection.isCollapsed && selection.end <= document.length &&
      (clickedOffset == null || (offset >= selection.start && offset < selection.end))) {
    final line = document.queryChild(selection.start);
    if (line.node == document.queryChild(selection.end - 1).node) {
      return _webUri(document.getPlainText(selection.start, selection.end - selection.start));
    }
  }
  return null;
}

Uri? _webUri(String text) {
  final value = text.trim();
  if (value.contains(RegExp(r'[\s\x00-\x1f\x7f\\]'))) return null;
  final uri = Uri.tryParse(value);
  return uri != null && (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty && uri.userInfo.isEmpty ? uri : null;
}

Widget webLinkContextMenu(BuildContext context, QuillRawEditorState state, Uri? link) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  return TextFieldTapRegion(child: AdaptiveTextSelectionToolbar.buttonItems(
    anchors: state.contextMenuAnchors,
    buttonItems: [
      if (link != null) ContextMenuButtonItem(label: 'Перейти по ссылке', onPressed: () async {
        state.hideToolbar();
        try {
          if (await launchUrl(link, mode: LaunchMode.externalApplication)) return;
        } catch (_) { /* Report launcher failure below. */ }
        if (messenger != null && messenger.mounted) {
          messenger.showSnackBar(const SnackBar(content: Text('Не удалось открыть ссылку')));
        }
      }),
      ...state.contextMenuButtonItems,
    ],
  ));
}
