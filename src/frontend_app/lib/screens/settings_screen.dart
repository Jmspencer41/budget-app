import 'package:flutter/material.dart';

import '../ledger.dart';
import '../theme.dart';

/// Admin settings. For now one section: add an account for someone else.
/// New sections go in the ListView below the accounts card.
class SettingsScreen extends StatefulWidget {
  final Ledger ledger;

  const SettingsScreen({super.key, required this.ledger});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _error;
  String? _success;
  bool _saving = false;

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _addAccount() async {
    final first = _firstName.text.trim();
    final last = _lastName.text.trim();
    final email = _email.text.trim();
    final password = _password.text;
    if (first.isEmpty || last.isEmpty || !email.contains('@') || password.length < 4) {
      setState(() {
        _error = 'Enter a name, a valid email, and a password of at least 4 characters.';
        _success = null;
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _success = null;
    });
    final problem = await widget.ledger.addAccount(
      firstName: first,
      lastName: last,
      email: email,
      password: password,
    );
    if (!mounted) return;
    if (!widget.ledger.signedIn) {
      Navigator.of(context).pop(); // session expired; the app is back on Sign in
      return;
    }
    setState(() {
      _saving = false;
      if (problem == null) {
        _success = 'Account created for $first. They can sign in with $email and the password you set.';
        _firstName.clear();
        _lastName.clear();
        _email.clear();
        _password.clear();
      } else {
        _error = problem;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SpaceBackground(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            const SectionHeader(title: 'Add an account'),
            const EmptyNote('Only the admin can add accounts. Share the email and password with the person, '
                'then add them to a budget from the budget page.'),
            GlassCard(
              tint: AppColors.moss,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: const Key('settings-first-name'),
                      controller: _firstName,
                      decoration: const InputDecoration(labelText: 'First name'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('settings-last-name'),
                      controller: _lastName,
                      decoration: const InputDecoration(labelText: 'Last name'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('settings-email'),
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(labelText: 'Email'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('settings-password'),
                      controller: _password,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Starting password'),
                      onSubmitted: (_) => _addAccount(),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(_error!, style: const TextStyle(color: AppColors.rust)),
                    ],
                    if (_success != null) ...[
                      const SizedBox(height: 12),
                      Text(_success!, style: const TextStyle(color: AppColors.moss)),
                    ],
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _saving ? null : _addAccount,
                      child: Text(_saving ? 'Adding...' : 'Add account'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}