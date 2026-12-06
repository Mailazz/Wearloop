import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/format.dart';
import '../../core/icons.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../../core/auth_state.dart';
import '../../data/repos.dart';
import 'auth_scaffold.dart';

class ForgotScreen extends StatefulWidget {
  const ForgotScreen({super.key});
  @override
  State<ForgotScreen> createState() => _ForgotScreenState();
}

class _ForgotScreenState extends State<ForgotScreen> {
  final _email = TextEditingController();
  bool _loading = false;
  bool _sent = false;
  String? _err;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final e = _email.text.trim();
    if (!e.contains('@')) {
      setState(() => _err = 'Enter the email you signed up with.');
      return;
    }
    setState(() {
      _loading = true;
      _err = null;
    });
    try {
      await AuthRepo().resetPassword(e);
      if (mounted) setState(() => _sent = true);
    } catch (x) {
      if (mounted) setState(() => _err = friendlyError(x));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      back: true,
      title: 'Forgot password',
      subtitle: _sent
          ? 'If an account exists for ${_email.text.trim()}, a reset link is on its way.'
          : 'Enter your email and we will send you a reset link.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_sent) ...[
            VField(
              controller: _email,
              hint: 'Email',
              prefix: const Icon(VI.mail, size: 20, color: V.muted),
              keyboard: TextInputType.emailAddress,
              action: TextInputAction.done,
              onSubmitted: (_) => _send(),
            ),
            const SizedBox(height: 14),
            if (_err != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(_err!, textAlign: TextAlign.center, style: ts(11.5, color: V.maroon)),
              ),
            PillButton('SEND LINK', loading: _loading, onPressed: _send),
          ] else
            PillButton('BACK TO LOG IN', onPressed: () => context.go('/login')),
        ],
      ),
    );
  }
}

class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key});
  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _pw = TextEditingController();
  bool _show = false;
  bool _loading = false;
  String? _err;

  @override
  void dispose() {
    _pw.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_pw.text.length < 6) {
      setState(() => _err = 'Password must be at least 6 characters.');
      return;
    }
    setState(() {
      _loading = true;
      _err = null;
    });
    try {
      await AuthRepo().updatePassword(_pw.text);
      authNotifier.endRecovery();
      if (mounted) {
        toast(context, 'Password updated.');
        context.go('/home');
      }
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'New password',
      subtitle: 'Choose a new password for your account.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VField(
            controller: _pw,
            hint: 'New password (min 6)',
            obscure: !_show,
            prefix: const Icon(VI.lock, size: 20, color: V.muted),
            suffix: GestureDetector(
              onTap: () => setState(() => _show = !_show),
              child: Icon(_show ? VI.eyeOff : VI.eye, size: 20, color: V.muted),
            ),
          ),
          const SizedBox(height: 14),
          if (_err != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(_err!, textAlign: TextAlign.center, style: ts(11.5, color: V.maroon)),
            ),
          PillButton('SAVE PASSWORD', loading: _loading, onPressed: _save),
        ],
      ),
    );
  }
}
