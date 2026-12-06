import 'package:flutter/material.dart';
import '../data.dart';
import '../format.dart';
import '../theme.dart';
import '../../data/repos.dart';
import 'common.dart';

/// Report: reason chips + optional details. type = listing | user | message
Future<void> showReportSheet(BuildContext context, String type, String targetId) async {
  String? reason;
  final details = TextEditingController();
  bool busy = false;
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => Padding(
        padding: EdgeInsets.fromLTRB(20, 18, 20, 20 + MediaQuery.of(c).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('REPORT', style: ts(14, w: FontWeight.w600, ls: 4, color: V.maroon)),
          const SizedBox(height: 6),
          Text('Tell us what is wrong. Reports are anonymous.', style: ts(12, w: FontWeight.w300, color: V.muted)),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final r in kReportReasons) VChip(r, selected: reason == r, onTap: () => setS(() => reason = r)),
          ]),
          const SizedBox(height: 14),
          VField(controller: details, hint: 'More details (optional)', maxLines: 3, minLines: 3),
          const SizedBox(height: 16),
          PillButton('SUBMIT REPORT', loading: busy, onPressed: reason == null
              ? null
              : () async {
                  setS(() => busy = true);
                  try {
                    await ProfileRepo().report(type, targetId, reason!, details.text.trim().isEmpty ? null : details.text.trim());
                    if (c.mounted) Navigator.pop(c);
                    if (context.mounted) toast(context, 'Thanks. We will review this.');
                  } catch (e) {
                    setS(() => busy = false);
                    if (c.mounted) toast(c, friendlyError(e), error: true);
                  }
                }),
        ]),
      ),
    ),
  );
  details.dispose();
}

Future<bool> confirmAndBlock(BuildContext context, String userId, String name) async {
  final ok = await confirmDialog(context,
      title: 'Block $name?',
      message: 'You will no longer see each other\'s listings or messages. You can unblock from Settings.',
      yes: 'BLOCK');
  if (!ok) return false;
  try {
    await ProfileRepo().block(userId);
    if (context.mounted) toast(context, '$name is blocked.');
    return true;
  } catch (e) {
    if (context.mounted) toast(context, friendlyError(e), error: true);
    return false;
  }
}

/// Payment ke baare me info box: app payment me shamil nahi hai.
class SafetyBox extends StatelessWidget {
  const SafetyBox({super.key});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: V.pinkCard, borderRadius: BorderRadius.circular(18)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('STAY SAFE', style: ts(10.5, w: FontWeight.w600, ls: 2, color: V.maroon)),
          const SizedBox(height: 8),
          Text(
            'Veloure does not handle any payments. Agree on price, deposit and how to pay directly with the other person, and only pay once you are happy. '
            'Meet in a public place, check the item first, and never share card numbers or passwords.',
            style: ts(11.5, w: FontWeight.w300, h: 1.6),
          ),
        ]),
      );
}
