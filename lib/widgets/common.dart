import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../services/inventory_store.dart';

void informUndo(BuildContext context, InventoryStore store, String message) {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final changeId = store.history.firstOrNull?.id;
  final mode = store.isDemo;
  messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      // Flutter 3.47은 action이 있으면 기본으로 계속 떠 있어 입력창을 가리므로 자동으로 닫음(화면 낭독 사용 시에는 유지)
      persist: MediaQuery.accessibleNavigationOf(context),
      duration: const Duration(seconds: 5),
      action: changeId == null
          ? null
          : SnackBarAction(
              label: '되돌리기',
              onPressed: () async {
                try {
                  if (store.isDemo != mode) throw StateError('mode changed');
                  await store.undo(changeId);
                  if (messenger.mounted) {
                    messenger.showSnackBar(
                      const SnackBar(content: Text('변경을 되돌렸어요.')),
                    );
                  }
                } catch (_) {
                  if (messenger.mounted) {
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text('이후 변경이 있어 바로 되돌릴 수 없어요. 변경 이력을 확인해주세요.'),
                      ),
                    );
                  }
                }
              },
            ),
    ),
  );
}

void inform(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String body, {
  String action = '확인하고 저장',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(body)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

class InfoBox extends StatelessWidget {
  const InfoBox(this.text, {super.key, this.icon = Icons.info_outline});
  final String text;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(vertical: 8),
    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
    decoration: BoxDecoration(
      color: const Color(0xFFEBEFF5),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFD9E0E8)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 16, color: FridgeTheme.sage),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.55,
              color: FridgeTheme.ink,
            ),
          ),
        ),
      ],
    ),
  );
}
