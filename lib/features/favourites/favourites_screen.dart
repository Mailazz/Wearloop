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
import '../listing/listing_card.dart';

class FavouritesScreen extends ConsumerStatefulWidget {
  const FavouritesScreen({super.key});
  @override
  ConsumerState<FavouritesScreen> createState() => _FavouritesScreenState();
}

class _FavouritesScreenState extends ConsumerState<FavouritesScreen> {
  List<Listing>? _items;
  String? _err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await FavRepo().list();
      if (mounted) setState(() {
        _items = l;
        _err = null;
      });
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    // dil hatane par list se bhi hata do
    final ids = ref.watch(favIdsP);
    final items = _items?.where((l) => ids.contains(l.id)).toList();
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          const ScreenTitle('Favourites'),
          Expanded(
            child: _err != null
                ? ErrorState(_err!, onRetry: _load)
                : items == null
                    ? const SingleChildScrollView(child: Padding(padding: EdgeInsets.only(top: 12), child: GridSkeleton()))
                    : items.isEmpty
                        ? EmptyState('Tap the heart on any dress\nto save it here.',
                            icon: VI.heart, action: 'BROWSE', onAction: () => context.go('/search'))
                        : RefreshIndicator(
                            color: V.maroon,
                            onRefresh: _load,
                            child: CustomScrollView(slivers: [
                              const SliverToBoxAdapter(child: SizedBox(height: 8)),
                              SliverListingGrid(items),
                              const SliverToBoxAdapter(child: SizedBox(height: 40)),
                            ]),
                          ),
          ),
        ]),
      ),
    );
  }
}
