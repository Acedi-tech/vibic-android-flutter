import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'chats.dart';
import 'login.dart';
import 'theme.dart';
import 'vibic_api.dart';

class SessionHome extends StatefulWidget {
  const SessionHome({required this.api, super.key});

  final VibicApi api;

  @override
  State<SessionHome> createState() => _SessionHomeState();
}

class _SessionHomeState extends State<SessionHome> {
  VibicJson? _user;
  bool _loading = true;
  String? _restoreError;
  late NavigatorState _navigator;

  @override
  void initState() {
    super.initState();
    widget.api.sessionExpired.addListener(_sessionChanged);
    _restore();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _navigator = Navigator.of(context);
  }

  @override
  void dispose() {
    widget.api.sessionExpired.removeListener(_sessionChanged);
    super.dispose();
  }

  void _sessionChanged() {
    if (!widget.api.sessionExpired.value || _loading) return;
    _navigator.popUntil((route) => route.isFirst);
    _signedIn(null);
  }

  void _signedIn(VibicJson? user) => setState(() => _user = user);

  Future<void> _restore() async {
    setState(() {
      _loading = true;
      _restoreError = null;
    });
    try {
      final user = await widget.api.restoreSession();
      if (mounted) _signedIn(user);
    } on VibicProblem catch (error) {
      if (mounted) setState(() => _restoreError = error.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const ScreenFrame(
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final restoreError = _restoreError;
    if (restoreError != null) {
      return ScreenFrame(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(restoreError, textAlign: TextAlign.center),
                TextButton(onPressed: _restore, child: const Text('Повторить')),
              ],
            ),
          ),
        ),
      );
    }
    final user = _user;
    if (user == null) {
      return LoginScreen(api: widget.api, onSignedIn: _signedIn);
    }
    if (user['first_name'] == null) {
      return _NameScreen(api: widget.api, onSaved: _signedIn);
    }
    return ChatsScreen(api: widget.api);
  }
}

class _NameScreen extends StatefulWidget {
  const _NameScreen({required this.api, required this.onSaved});

  final VibicApi api;
  final ValueChanged<VibicJson> onSaved;

  @override
  State<_NameScreen> createState() => _NameScreenState();
}

class _NameScreenState extends State<_NameScreen> {
  final _name = TextEditingController();
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Введите имя');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final user = await widget.api.completeRegistration(name);
      if (mounted) widget.onSaved(user);
    } on VibicProblem catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScreenFrame(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 72, 24, 24),
        children: [
          Text(
            'Как вас зовут?',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 32),
          TextField(
            controller: _name,
            readOnly: _saving,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            inputFormatters: [LengthLimitingTextInputFormatter(64)],
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(labelText: 'Имя', errorText: _error),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Сохраняем…' : 'Продолжить'),
          ),
        ],
      ),
    );
  }
}
