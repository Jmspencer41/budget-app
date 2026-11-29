import 'package:flutter/material.dart';

import '../ledger.dart';
import '../models.dart';
import '../theme.dart';

/// First run on a fresh server. The account made here is the server admin,
/// who can then add everyone else's account from Settings.
class SetupScreen extends StatefulWidget {
  final Ledger ledger;

  const SetupScreen({super.key, required this.ledger});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _error = widget.ledger.error;
    widget.ledger.addListener(_onLedger);
  }

  void _onLedger() {
    if (!mounted) return;
    setState(() => _error = widget.ledger.error);
  }

  @override
  void dispose() {
    widget.ledger.removeListener(_onLedger);
    _firstName.dispose();
    _lastName.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    final first = _firstName.text.trim();
    final last = _lastName.text.trim();
    final email = _email.text.trim();
    final password = _password.text;
    if (first.isEmpty || last.isEmpty || !email.contains('@') || password.length < 4) {
      setState(() => _error = 'Enter your name, a valid email, and a password of at least 4 characters.');
      return;
    }
    if (password != _confirm.text) {
      setState(() => _error = 'The two passwords do not match.');
      return;
    }
    setState(() => _error = null);
    widget.ledger.setupAdmin(
      Account(firstName: first, lastName: last, email: email, password: password),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SpaceBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 32),
            children: [
              Text('Set up your server', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              const Text(
                'This server has no accounts yet. The account you create now is the admin: '
                'you use it like any other account, and it can add accounts for everyone else in Settings.',
                style: TextStyle(color: AppColors.inkFade),
              ),
              const SizedBox(height: 24),
              TextField(
                key: const Key('setup-first-name'),
                controller: _firstName,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'First name'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('setup-last-name'),
                controller: _lastName,
                decoration: const InputDecoration(labelText: 'Last name'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('setup-email'),
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('setup-password'),
                controller: _password,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Password'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('setup-confirm'),
                controller: _confirm,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Confirm password'),
                onSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: AppColors.rust)),
              ],
              const SizedBox(height: 20),
              FilledButton(onPressed: _submit, child: const Text('Create admin account')),
            ],
          ),
        ),
      ),
    );
  }
}