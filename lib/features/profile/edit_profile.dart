import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/data.dart';
import '../../core/format.dart';
import '../../core/icons.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repos.dart';
import 'avatar_picker.dart';

/// Proper edit profile: photo, naam, username, bio, shehar, phone (sirf aapko dikhta hai).
class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});
  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  final _name = TextEditingController();
  final _user = TextEditingController();
  final _bio = TextEditingController();
  final _phone = TextEditingController();
  String? _city;
  String? _avatar;
  Profile? _p;
  bool _loading = true;
  bool _saving = false;
  String? _err;
  String? _userErr;
  String _origUser = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await ProfileRepo().get(myId);
      final phone = await ProfileRepo().getPhone();
      if (!mounted) return;
      setState(() {
        _p = p;
        _name.text = p?.fullName ?? '';
        _user.text = p?.username ?? '';
        _origUser = p?.username ?? '';
        _bio.text = p?.bio ?? '';
        _phone.text = phone ?? '';
        _city = p?.city;
        _avatar = p?.avatarUrl;
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() {
        _err = friendlyError(e);
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _user.dispose();
    _bio.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final u = _user.text.trim().toLowerCase();
    if (_name.text.trim().isEmpty) {
      setState(() => _err = 'Please enter your name.');
      return;
    }
    if (!RegExp(r'^[a-z0-9_]{3,20}$').hasMatch(u)) {
      setState(() => _userErr = '3-20 characters: a-z, 0-9 and _ only');
      return;
    }
    setState(() {
      _saving = true;
      _err = null;
      _userErr = null;
    });
    try {
      if (u != _origUser) {
        final ok = await AuthRepo().usernameAvailable(u);
        if (!ok) {
          setState(() {
            _userErr = 'This username is taken';
            _saving = false;
          });
          return;
        }
      }
      await ProfileRepo().update({
        'full_name': _name.text.trim(),
        'username': u,
        'bio': _bio.text.trim().isEmpty ? null : _bio.text.trim(),
        'city': _city,
        'setup_done': true,
      });
      await ProfileRepo().setPhone(_phone.text.trim());
      ref.invalidate(myProfileP);
      if (mounted) {
        toast(context, 'Profile saved.');
        context.pop();
      }
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _label(String t, {String? hint}) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 20, 0, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t.toUpperCase(), style: ts(10.5, w: FontWeight.w600, ls: 2, color: V.maroon)),
          if (hint != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(hint, style: ts(10.5, w: FontWeight.w300, color: V.muted))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          const ScreenTitle('Edit profile'),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: V.maroon))
                : _p == null
                    ? ErrorState(_err ?? 'Could not load your profile.', onRetry: _load)
                    : SingleChildScrollView(
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Center(
                            child: AvatarPicker(
                              url: _avatar,
                              name: _name.text.isEmpty ? _p!.username : _name.text,
                              onChanged: (u) {
                                setState(() => _avatar = u);
                                ref.invalidate(myProfileP);
                              },
                            ),
                          ),
                          const SizedBox(height: 6),
                          Center(child: Text('Tap the photo to change it', style: ts(11, w: FontWeight.w300, color: V.muted))),
                          _label('Full name'),
                          VField(controller: _name, hint: 'Your name', caps: TextCapitalization.words, onChanged: (_) => setState(() {})),
                          _label('Username'),
                          VField(controller: _user, hint: 'username', prefixText: '@', error: _userErr),
                          _label('Bio', hint: 'A line about you and your style'),
                          VField(controller: _bio, hint: 'Write something short', maxLines: 4, minLines: 3, maxLength: 160, caps: TextCapitalization.sentences),
                          _label('City'),
                          Container(
                            height: 50,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            decoration: BoxDecoration(color: V.fill, borderRadius: BorderRadius.circular(14)),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: kCities.contains(_city) ? _city : null,
                                isExpanded: true,
                                hint: Text(_city ?? 'Select your city', style: ts(12.5, w: FontWeight.w300, color: V.muted)),
                                style: ts(13),
                                borderRadius: BorderRadius.circular(14),
                                dropdownColor: Colors.white,
                                items: [for (final c in kCities) DropdownMenuItem(value: c, child: Text(c, style: ts(13)))],
                                onChanged: (v) => setState(() => _city = v),
                              ),
                            ),
                          ),
                          _label('Phone', hint: 'Only you can see this. It is never shown on your profile.'),
                          VField(controller: _phone, hint: '03XX XXXXXXX', keyboard: TextInputType.phone, prefix: const Icon(VI.phone, size: 19, color: V.muted)),
                          const SizedBox(height: 24),
                          if (_err != null)
                            Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_err!, textAlign: TextAlign.center, style: ts(11.5, color: V.maroon))),
                          PillButton('SAVE', loading: _saving, onPressed: _save),
                        ]),
                      ),
          ),
        ]),
      ),
    );
  }
}
