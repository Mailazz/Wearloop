import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/auth_state.dart';
import 'core/env.dart';
import 'core/theme.dart';
import 'router.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kSupabaseAnonKey.startsWith('PASTE')) {
    runApp(const _SetupMissing());
    return;
  }
  await Supabase.initialize(url: kSupabaseUrl, anonKey: kSupabaseAnonKey);
  authNotifier = AuthNotifier();
  runApp(const ProviderScope(child: VeloureApp()));
}

class VeloureApp extends StatelessWidget {
  const VeloureApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp.router(
        title: 'Veloure',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        routerConfig: appRouter,
      );
}

class _SetupMissing extends StatelessWidget {
  const _SetupMissing();
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                'lib/core/env.dart me kSupabaseAnonKey paste karo (Supabase > Project Settings > API > anon public key).',
                textAlign: TextAlign.center,
                style: ts(14, color: V.maroon),
              ),
            ),
          ),
        ),
      );
}
