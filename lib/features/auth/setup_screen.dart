import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/auth_state.dart';
import '../../core/data.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repos.dart';
import '../profile/avatar_picker.dart';

/// Pehli baar login ke baad: naam, photo, shehar.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});
  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  final _name = TextEditingController();
  String? _city;
  String? _avatar;
  Profile? _p;
  bool _loading = true;
  bool _saving = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await ProfileRepo().get(myId);
      if (!mounted) return;
      setState(() {
        _p = p;
        _name.text = p?.fullName ?? '';
        _city = kCities.contains(p?.city) ? p?.city : null;
        _avatar = p?.avatarUrl;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _finish({bool skip = false}) async {
    if (!skip && _name.text.trim().isEmpty) {
      setState(() => _err = 'Please enter your name.');
      return;
    }
    setState(() {
      _saving = true;
      _err = null;
    });
    try {
      await ProfileRepo().update({
        if (!skip) 'full_name': _name.text.trim(),
        if (!skip && _city != null) 'city': _city,
        'setup_done': true,
      });
      ref.invalidate(myProfileP);
      authNotifier.markSetupDone();
      if (mounted) context.go('/home');
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator(color: V.maroon))
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(26, 24, 26, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(child: Text('VELOURE', style: ts(18, w: FontWeight.w600, ls: 8, color: V.maroon))),
                    const SizedBox(height: 26),
                    Text('SET UP YOUR PROFILE',
                        textAlign: TextAlign.center, style: ts(14, w: FontWeight.w600, ls: 4, color: V.maroon)),
                    const SizedBox(height: 8),
                    Text('Add a photo and your name so people know who they are talking to.',
                        textAlign: TextAlign.center, style: ts(12, w: FontWeight.w300, color: V.muted, h: 1.5)),
                    const SizedBox(height: 26),
                    Center(
                      child: AvatarPicker(
                        url: _avatar,
                        name: _name.text.isEmpty ? (_p?.username ?? '') : _name.text,
                        onChanged: (u) => setState(() => _avatar = u),
                      ),
                    ),
                    const SizedBox(height: 26),
                    VField(
                        controller: _name,
                        hint: 'Full name',
                        caps: TextCapitalization.words,
                        onChanged: (_) => setState(() {})),
                    const SizedBox(height: 12),
                    _CityPicker(value: _city, onChanged: (c) => setState(() => _city = c)),
                    const SizedBox(height: 16),
                    if (_err != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(_err!, textAlign: TextAlign.center, style: ts(11.5, color: V.maroon)),
                      ),
                    PillButton('CONTINUE', loading: _saving, onPressed: _finish),
                    const SizedBox(height: 6),
                    Center(child: TextLink('SKIP FOR NOW', color: V.muted, onTap: () => _finish(skip: true))),
                  ],
                ),
              ),
      ),
    );
  }
}

class _CityPicker extends StatelessWidget {
  final String? value;
  final ValueChanged<String?> onChanged;
  const _CityPicker({required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(color: V.fill, borderRadius: BorderRadius.circular(14)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          hint: Text('City', style: ts(12.5, w: FontWeight.w300, color: V.muted)),
          style: ts(13),
          borderRadius: BorderRadius.circular(14),
          dropdownColor: Colors.white,
          items: [for (final c in kCities) DropdownMenuItem(value: c, child: Text(c, style: ts(13)))],
          onChanged: onChanged,
        ),
      ),
    );
  }
}
