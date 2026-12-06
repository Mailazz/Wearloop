import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'models.dart';
import 'repos.dart';

final uidP = StreamProvider<String?>((ref) async* {
  yield db.auth.currentUser?.id;
  yield* db.auth.onAuthStateChange.map((s) => s.session?.user.id).distinct();
});

final myProfileP = FutureProvider<Profile?>((ref) async {
  final uid = ref.watch(uidP).valueOrNull;
  if (uid == null) return null;
  return ProfileRepo().get(uid);
});

class FavNotifier extends StateNotifier<Set<String>> {
  FavNotifier() : super(<String>{}) {
    load();
  }
  Future<void> load() async {
    if (db.auth.currentUser == null) return;
    try {
      state = await FavRepo().ids();
    } catch (_) {}
  }

  Future<void> toggle(String id) async {
    final had = state.contains(id);
    state = had ? ({...state}..remove(id)) : {...state, id};
    try {
      if (had) {
        await FavRepo().remove(id);
      } else {
        await FavRepo().add(id);
      }
    } catch (e) {
      state = had ? {...state, id} : ({...state}..remove(id));
      rethrow;
    }
  }
}

final favIdsP = StateNotifierProvider<FavNotifier, Set<String>>((ref) {
  ref.watch(uidP);
  return FavNotifier();
});

final notifUnreadP = StreamProvider<int>((ref) async* {
  final uid = ref.watch(uidP).valueOrNull;
  if (uid == null) {
    yield 0;
    return;
  }
  yield* db
      .from('notifications')
      .stream(primaryKey: ['id'])
      .eq('user_id', uid)
      .map((rows) => rows.where((r) => r['read_at'] == null).length);
});

/// Inbox list: realtime messages aate hi dobara load hoti hai.
final convsP = StreamProvider<List<Conversation>>((ref) {
  final uid = ref.watch(uidP).valueOrNull;
  final ctrl = StreamController<List<Conversation>>();
  if (uid == null) {
    ctrl.add(const []);
    ref.onDispose(ctrl.close);
    return ctrl.stream;
  }
  Future<void> load() async {
    try {
      final r = await ChatRepo().conversations();
      if (!ctrl.isClosed) ctrl.add(r);
    } catch (e) {
      if (!ctrl.isClosed) ctrl.addError(e);
    }
  }

  load();
  final ch = db
      .channel('inbox_${DateTime.now().microsecondsSinceEpoch}')
      .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'messages',
          callback: (_) => load())
      .subscribe();
  ref.onDispose(() {
    db.removeChannel(ch);
    ctrl.close();
  });
  return ctrl.stream;
});

final chatsUnreadP = Provider<int>((ref) {
  final list = ref.watch(convsP).valueOrNull ?? const [];
  return list.where((c) => !c.muted && (c.unread > 0 || c.markedUnread)).length;
});

final countsP = FutureProvider.autoDispose<ProfileCounts>((ref) async {
  ref.watch(uidP);
  return ProfileRepo().counts();
});
