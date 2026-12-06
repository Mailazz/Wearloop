import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/format.dart';
import '../../core/icons.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/status.dart';
import '../../data/v4.dart';

/// "Verification & payments": sab requests ek jagah, hamesha status ke sath.
class SubmissionsScreen extends ConsumerWidget {
  const SubmissionsScreen({super.key});

  String _chipStatus(Submission s) {
    if (s.status == 'open') return 'pending';
    if (s.status == 'resolved' || s.status == 'upheld') return 'approved';
    return s.status;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(submissionsP);
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          const ScreenTitle('Verification & payments'),
          Expanded(
            child: RefreshIndicator(
              color: V.maroon,
              onRefresh: () async => ref.refresh(submissionsP.future),
              child: a.when(
                loading: () => ListView(padding: const EdgeInsets.all(20), children: [
                  for (var i = 0; i < 4; i++)
                    const Padding(padding: EdgeInsets.only(bottom: 12), child: Skeleton(height: 84, radius: 18)),
                ]),
                error: (e, _) => ListView(children: [SizedBox(height: 300, child: ErrorState(friendlyError(e), onRetry: () => ref.invalidate(submissionsP)))]),
                data: (list) {
                  if (list.isEmpty) {
                    return ListView(children: [
                      SizedBox(
                        height: 380,
                        child: EmptyState('Nothing here yet. Your verification, boost and problem reports will show up here.',
                            icon: VI.list, action: 'GET VERIFIED', onAction: () => context.push('/verify')),
                      ),
                    ]);
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (c, i) {
                      final s = list[i];
                      final tappable = s.kind == 'dispute' || (s.kind == 'verification' && s.status == 'rejected');
                      return GestureDetector(
                        onTap: !tappable
                            ? null
                            : () {
                                if (s.kind == 'dispute') context.push('/dispute/${s.id}');
                                if (s.kind == 'verification') context.push('/verify');
                              },
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(color: V.pinkCard, borderRadius: BorderRadius.circular(18)),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(child: Text(s.title, style: ts(13.5, w: FontWeight.w500))),
                              StatusChip(s.statusLabel, _chipStatus(s)),
                            ]),
                            const SizedBox(height: 6),
                            Text(
                              [
                                if (s.amount != null) money(s.amount),
                                if (s.reason != null && s.kind != 'verification') s.reason!,
                                relTime(s.createdAt),
                              ].join('  ·  '),
                              style: ts(11, w: FontWeight.w300, color: V.muted),
                            ),
                            if (s.note != null && s.note!.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(s.note!, style: ts(11.5, w: FontWeight.w300, h: 1.5)),
                            ],
                            if (tappable) ...[
                              const SizedBox(height: 8),
                              Text(s.kind == 'dispute' ? 'OPEN' : 'TRY AGAIN', style: ts(10.5, w: FontWeight.w600, ls: 1.5, color: V.maroon)),
                            ],
                          ]),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
