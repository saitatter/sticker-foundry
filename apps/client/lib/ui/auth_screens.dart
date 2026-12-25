import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../core/store.dart';
import 'common.dart';

class AuthScreen extends StatefulWidget {
  final FoundryStore store;
  final VoidCallback browse;
  const AuthScreen({super.key, required this.store, required this.browse});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final email = TextEditingController(),
      password = TextEditingController(),
      name = TextEditingController(),
      invite = TextEditingController();
  bool register = false, visible = false;
  @override
  void dispose() {
    for (final c in [email, password, name, invite]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 450),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Image.asset(
                      'assets/brand/sticker-foundry-icon.png',
                      width: 88,
                      height: 88,
                      semanticLabel: 'Sticker Foundry logo',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    s.instanceName,
                    style: Theme.of(context).textTheme.headlineMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Make something worth sharing.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 28),
                  messages(s),
                  if (register)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: TextField(
                        controller: name,
                        decoration: const InputDecoration(
                          labelText: 'Display name',
                        ),
                      ),
                    ),
                  TextField(
                    controller: email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.username],
                    decoration: const InputDecoration(labelText: 'Email'),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: password,
                    obscureText: !visible,
                    autofillHints: const [AutofillHints.password],
                    decoration: InputDecoration(
                      labelText: 'Password',
                      suffixIcon: action(
                        visible ? Icons.visibility_off : Icons.visibility,
                        'Show password',
                        () => setState(() => visible = !visible),
                      ),
                    ),
                  ),
                  if (register)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: TextField(
                        controller: invite,
                        decoration: const InputDecoration(
                          labelText: 'Registration invite code (optional)',
                        ),
                      ),
                    ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: s.busy
                        ? null
                        : () => s.run(
                            () => s.authenticate(
                              email.text,
                              password.text,
                              name: register ? name.text : null,
                              invite: invite.text,
                            ),
                          ),
                    child: Text(register ? 'Create account' : 'Sign in'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => register = !register),
                    child: Text(
                      register
                          ? 'Already have an account? Sign in'
                          : 'Create an account',
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final d = await formDialog(
                        context,
                        'Reset password',
                        {'email': 'Email'},
                        values: {'email': email.text},
                      );
                      if (d != null) {
                        await s.run(
                          () => s.api.request(
                            'auth/password/reset/request',
                            method: 'POST',
                            auth: false,
                            data: d,
                          ),
                          success: 'If the account exists, reset instructions have been sent.',
                        );
                      }
                    },
                    child: const Text('Forgot password?'),
                  ),
                  OutlinedButton(
                    onPressed: widget.browse,
                    child: const Text('Explore public packs'),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.dns_outlined),
                    label: const Text('Server connection'),
                    onPressed: () async {
                      final d = await formDialog(
                        context,
                        'Server connection',
                        {'url': 'API server URL'},
                        values: {'url': s.api.baseUrl},
                      );
                      if (d != null) await s.run(() => s.server(d['url']));
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ResetScreen extends StatefulWidget {
  final FoundryStore store;
  final String token;
  const ResetScreen({super.key, required this.store, required this.token});
  @override
  State<ResetScreen> createState() => _ResetScreenState();
}

class _ResetScreenState extends State<ResetScreen> {
  final form = GlobalKey<FormState>();
  final password = TextEditingController(),
      confirmation = TextEditingController();
  bool visible = false;

  @override
  void dispose() {
    password.dispose();
    confirmation.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (widget.store.busy || !form.currentState!.validate()) return;
    await widget.store.run(() async {
      await widget.store.api.request(
        'auth/password/reset/confirm',
        method: 'POST',
        auth: false,
        data: {'newPassword': password.text, 'token': widget.token},
      );
      await widget.store.signOut();
    }, success: 'Password reset. Sign in with your new password.');
    if (mounted && widget.store.error == null) context.go('/login');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (_, _) => Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: () => context.go('/login')),
        title: const Text('Reset password'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Form(
              key: form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  messages(widget.store),
                  if (widget.token.isEmpty)
                    const Text(
                      'This reset link is incomplete. Request a new link from the sign-in screen.',
                    )
                  else ...[
                    TextFormField(
                      controller: password,
                      obscureText: !visible,
                      autofillHints: const [AutofillHints.newPassword],
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: 'New password',
                        suffixIcon: action(
                          visible ? Icons.visibility_off : Icons.visibility,
                          visible ? 'Hide passwords' : 'Show passwords',
                          () => setState(() => visible = !visible),
                        ),
                      ),
                      validator: (value) => (value?.length ?? 0) < 8
                          ? 'Use at least 8 characters'
                          : null,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: confirmation,
                      obscureText: !visible,
                      autofillHints: const [AutofillHints.newPassword],
                      decoration: const InputDecoration(
                        labelText: 'Confirm password',
                      ),
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => submit(),
                      validator: (value) => value != password.text
                          ? 'Passwords do not match'
                          : null,
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: widget.store.busy ? null : submit,
                      child: Text(
                        widget.store.busy ? 'Resetting…' : 'Reset password',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
