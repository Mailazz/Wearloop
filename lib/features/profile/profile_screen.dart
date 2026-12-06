import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/format.dart';
import '../../core/icons.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repos.dart';
import '../../data/v4.dart';
import '../../core/widgets/status.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pa = ref.watch(myProfileP);
    final counts = ref.watch(countsP).valueOrNull ?? const ProfileCounts();
    final settings = ref.watch(settingsP).valueOrNull ?? const AppSettings();
    final me = pa.valueOrNull;
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: V.maroon,
        onRefresh: () async {
          ref.invalidate(myProfileP);
          ref.invalidate(countsP);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 130),
          children: [
            const ScreenTitle('Profile', back: false),
            pa.when(
              loading: () => const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator(color: V.maroon))),
              error: (e, _) => SizedBox(height: 240, child: ErrorState(friendlyError(e), onRetry: () => ref.invalidate(myProfileP))),
              data: (p) {
                if (p == null) return const SizedBox.shrink();
                return Column(children: [
                  const SizedBox(height: 8),
                  Avatar(url: p.avatarUrl, name: p.displayName, size: 96),
                  const SizedBox(height: 14),
                  Text(p.displayName, style: ts(18, w: FontWeight.w500)),
                  const SizedBox(height: 3),
                  Text('@${p.username}', style: ts(12, w: FontWeight.w300, color: V.muted)),
                  if ((p.city ?? '').isNotEmpty)
                    Padding(padding: const EdgeInsets.only(top: 2), child: Text(p.city!, style: ts(12, w: FontWeight.w300, color: V.muted))),
                  Padding(padding: const EdgeInsets.only(top: 10), child: TrustBadges(p)),
                  if (p.ratingCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: GestureDetector(
                        onTap: () => context.push('/reviews/${p.id}'),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          StarRow(p.ratingAvg),
                          const SizedBox(width: 6),
                          Text('${p.ratingAvg.toStringAsFixed(1)} (${p.ratingCount})', style: ts(11.5, w: FontWeight.w400, color: V.muted)),
                        ]),
                      ),
                    ),
                  if ((p.bio ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(36, 12, 36, 0),
                      child: Text(p.bio!, textAlign: TextAlign.center, style: ts(12, w: FontWeight.w300, h: 1.55)),
                    ),
                  const SizedBox(height: 16),
                  SizedBox(width: 180, child: PillButton('EDIT PROFILE', outline: true, height: 44, onPressed: () => context.push('/edit-profile'))),
                ]);
              },
            ),
            const Heading('My activity'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.7,
                children: [
                  _tile(context, '${counts.active + counts.onRent}', 'Active listings', () => context.push('/my-listings?tab=0')),
                  _tile(context, '${counts.pendingRequests}', 'Requests to review', () => context.push('/requests?tab=0'), highlight: counts.pendingRequests > 0),
                  _tile(context, '${counts.drafts}', 'Drafts', () => context.push('/my-listings?tab=2')),
                  _tile(context, '${counts.sold}', 'Sold', () => context.push('/my-listings?tab=3')),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _row(context, VI.list, 'My listings', () => context.push('/my-listings')),
            _row(context, VI.calendar, 'Rental requests', () => context.push('/requests')),
            _row(context, VI.heart, 'Favourites', () => context.push('/favourites')),
            _row(context, VI.bell, 'Notifications', () => context.push('/notifications')),
            _row(context, VI.star, 'My reviews', () => context.push('/reviews/${pa.valueOrNull?.id ?? myId}')),
            const Heading('Trust & safety'),
            _row(context, VI.shield, me?.isVerified == true ? 'Verified badge (active)' : 'Get Verified badge', () => context.push('/verify')),
            if (settings.proOn) _row(context, VI.star, me?.isPro == true ? 'Veloure Pro (active)' : 'Veloure Pro', () => context.push('/pro')),
            _row(context, VI.list, 'Verification & payments', () => context.push('/submissions')),
            _row(context, VI.lock, 'Safety Center', () => context.push('/safety')),
            _row(context, VI.info, 'Help', () => context.push('/help')),
            if (me?.isAdmin == true) ...[
              const Heading('Admin'),
              _row(context, VI.gear, 'Admin panel', () => context.push('/admin')),
            ],
            const SizedBox(height: 8),
            _row(context, VI.gear, 'Settings', () => context.push('/settings')),
          ],
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, String n, String label, VoidCallback tap, {bool highlight = false}) => GestureDetector(
        onTap: tap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: highlight ? V.maroon : V.pinkCard, borderRadius: BorderRadius.circular(18)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(n, style: ts(24, w: FontWeight.w300, color: highlight ? Colors.white : V.maroon)),
            const SizedBox(height: 2),
            Text(label, style: ts(11, w: FontWeight.w400, color: highlight ? Colors.white : V.ink)),
          ]),
        ),
      );

  Widget _row(BuildContext context, IconData i, String t, VoidCallback tap) => InkWell(
        onTap: tap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
          child: Row(children: [
            Icon(i, size: 22, color: V.maroon),
            const SizedBox(width: 16),
            Expanded(child: Text(t, style: ts(13.5, w: FontWeight.w400))),
            const Icon(VI.forward, size: 16, color: V.muted),
          ]),
        ),
      );
}
