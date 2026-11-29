import 'package:flutter/material.dart';

import '../api.dart';
import '../ledger.dart';
import '../models.dart';
import '../theme.dart';

class AccountScreen extends StatefulWidget {
  final Ledger ledger;

  const AccountScreen({super.key, required this.ledger});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  late final TextEditingController _firstName;
  late final TextEditingController _lastName;
  late final TextEditingController _email;
  late final TextEditingController _password;
  String? _error;
  bool _signingIn = false;

  bool get _hasAccount => widget.ledger.account != null;
  bool get _remote => apiBaseUrl.isNotEmpty;
  bool get _showSignIn => _signingIn;

  @override
  void initState() {
    super.initState();
    final account = widget.ledger.account;
    _firstName = TextEditingController();
    _lastName = TextEditingController();
    _email = TextEditingController(text: account?.email ?? '');
    _password = TextEditingController();
    _signingIn = _hasAccount; // a saved account starts on Sign in; remote mode can still switch to Create account
    _error = widget.ledger.error; // e.g. "Sign in again..." set just before this screen appeared
    widget.ledger.addListener(_onLedger);
  }

  void _onLedger() {
    if (!mounted) return;
    setState(() {
      _error = widget.ledger.error;
      if (_error != null && _error!.contains('already exists')) _signingIn = true;
    });
  }

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _email.dispose();
    widget.ledger.removeListener(_onLedger);
    _password.dispose();
    super.dispose();
  }

  void _toggleMode() {
    setState(() {
      _signingIn = !_signingIn;
      _password.clear();
      _error = null;
    });
  }

  void _submit() {
    if (_showSignIn) {
      final ok = widget.ledger.signIn(_email.text, _password.text);
      if (!ok) setState(() => _error = 'That email or password does not match this device.');
      return;
    }
    final first = _firstName.text.trim();
    final last = _lastName.text.trim();
    final email = _email.text.trim();
    final password = _password.text;
    if (first.isEmpty || last.isEmpty || !email.contains('@') || password.length < 4) {
      setState(() => _error = 'Enter your name, a valid email, and a password of at least 4 characters.');
      return;
    }
    widget.ledger.createAccount(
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
              Text(
                _showSignIn ? 'Sign in' : 'Create account',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                !_remote
                    ? (_hasAccount
                        ? 'Sign in to the account saved on this device.'
                        : 'Budget Buddy keeps your budgets on this device. Create an account to start.')
                    : (_showSignIn
                        ? 'Sign in to the account on your home server.'
                        : 'Create an account on your home server. Budgets are stored in the database, not only on this device.'),
                style: const TextStyle(color: AppColors.inkFade),
              ),
              const SizedBox(height: 24),
              if (!_showSignIn) ...[
                TextField(
                  key: const Key('account-first-name'),
                  controller: _firstName,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'First name'),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('account-last-name'),
                  controller: _lastName,
                  decoration: const InputDecoration(labelText: 'Last name'),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                key: const Key('account-email'),
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('account-password'),
                controller: _password,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Password'),
                onSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: AppColors.rust)),
              ],
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _submit,
                child: Text(_showSignIn ? 'Sign in' : 'Create account'),
              ),
              if (_remote) // always in remote mode, so a second person can sign up in a browser that has an account saved
                TextButton(
                  onPressed: _toggleMode,
                  child: Text(_signingIn ? 'Need an account? Create one' : 'Already have an account? Sign in'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}