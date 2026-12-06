import 'package:flutter/material.dart';
import '../../core/format.dart';
import '../../core/icons.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../../data/repos.dart';

/// 1-5 star + optional comment. true = review save hua.
Future<bool> showReviewSheet(
  BuildContext context, {
  required String reviewedUserId,
  required String name,
  String? rentRequestId,
  String? listingId,
}) async {
  int rating = 0;
  final c = TextEditingController();
  bool busy = false;
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => Padding(
        padding: EdgeInsets.fromLTRB(22, 20, 22, 22 + MediaQuery.of(ctx).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('REVIEW $name'.toUpperCase(), style: ts(13, w: FontWeight.w600, ls: 3, color: V.maroon)),
          const SizedBox(height: 16),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (int i = 1; i <= 5; i++)
              GestureDetector(
                onTap: () => setS(() => rating = i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Icon(i <= rating ? VI.starFill : VI.star, size: 36, color: V.maroon),
                ),
              ),
          ]),
          const SizedBox(height: 16),
          VField(controller: c, hint: 'Write a short review (optional)', maxLines: 4, minLines: 3, maxLength: 400),
          const SizedBox(height: 16),
          PillButton('SUBMIT', loading: busy, onPressed: rating == 0
              ? null
              : () async {
                  setS(() => busy = true);
                  try {
                    await ReviewRepo().add(
                      reviewedUserId: reviewedUserId,
                      rating: rating,
                      comment: c.text.trim().isEmpty ? null : c.text.trim(),
                      rentRequestId: rentRequestId,
                      listingId: listingId,
                    );
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  } catch (e) {
                    setS(() => busy = false);
                    if (ctx.mounted) toast(ctx, friendlyError(e), error: true);
                  }
                }),
        ]),
      ),
    ),
  );
  c.dispose();
  if (r == true && context.mounted) toast(context, 'Thanks for your review.');
  return r ?? false;
}
