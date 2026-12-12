import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class PasswordScreen extends StatefulWidget {
  const PasswordScreen({super.key});

  @override
  State<PasswordScreen> createState() => _PasswordScreenState();
}

class _PasswordScreenState extends State<PasswordScreen> {
  final _rng = Random.secure();
  double _length = 16;
  bool _upper = true;
  bool _lower = true;
  bool _digits = true;
  bool _symbols = true;
  bool _pronounceable = false;
  String _password = '';

  @override
  void initState() {
    super.initState();
    _generate();
  }

  void _generate() {
    setState(() {
      _password =
          _pronounceable ? _makePronounceable(_length.round()) : _makeRandom();
    });
  }

  /// Copy the generated password, then auto-clear the clipboard after a short
  /// delay so a sensitive secret doesn't linger for other apps to read — but
  /// only if the clipboard still holds *this* password (don't clobber something
  /// the user copied afterwards).
  void _copyPassword() {
    final copied = _password;
    if (copied.isEmpty) return;
    Clipboard.setData(ClipboardData(text: copied));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied — clipboard clears in 45s')),
    );
    Future.delayed(const Duration(seconds: 45), () async {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (data?.text == copied) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    });
  }

  String _makeRandom() {
    const upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
    const lower = 'abcdefghijkmnpqrstuvwxyz';
    const digits = '23456789';
    const symbols = '!@#\$%^&*()-_=+[]{}?';
    var pool = '';
    if (_upper) pool += upper;
    if (_lower) pool += lower;
    if (_digits) pool += digits;
    if (_symbols) pool += symbols;
    if (pool.isEmpty) pool = lower;
    return List.generate(
        _length.round(), (_) => pool[_rng.nextInt(pool.length)]).join();
  }

  String _makePronounceable(int len) {
    const cons = 'bcdfghjklmnprstvwz';
    const vowels = 'aeiou';
    final buf = StringBuffer();
    var useCons = true;
    while (buf.length < len) {
      final src = useCons ? cons : vowels;
      var ch = src[_rng.nextInt(src.length)];
      if (_upper && (!_lower || buf.length % 4 == 0)) {
        ch = ch.toUpperCase();
      }
      buf.write(ch);
      useCons = !useCons;
    }
    var out = buf.toString().substring(0, len);
    // Sprinkle a digit without clobbering the guaranteed uppercase letter at 0.
    if (_digits && len > 2) {
      final i = 1 + _rng.nextInt(len - 1);
      out = out.replaceRange(i, i + 1, '${_rng.nextInt(10)}');
    }
    if (_symbols && len > 3) {
      const syms = '!@#%&*';
      final i = 2 + _rng.nextInt(len - 2);
      out = out.replaceRange(i, i + 1, syms[_rng.nextInt(syms.length)]);
    }
    return out;
  }

  // 0..4 strength score.
  int get _strength {
    var score = 0;
    if (_password.length >= 8) score++;
    if (_password.length >= 14) score++;
    if (RegExp(r'[A-Z]').hasMatch(_password) &&
        RegExp(r'[a-z]').hasMatch(_password)) {
      score++;
    }
    if (RegExp(r'[0-9]').hasMatch(_password)) score++;
    if (RegExp(r'[^A-Za-z0-9]').hasMatch(_password)) score++;
    return score.clamp(0, 4);
  }

  @override
  Widget build(BuildContext context) {
    final labels = ['Very weak', 'Weak', 'Fair', 'Strong', 'Very strong'];
    final colors = [
      Colors.red,
      Colors.orange,
      Colors.amber,
      Colors.lightGreen,
      Colors.green
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Password Generator')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  SelectableText(
                    _password,
                    style: const TextStyle(
                        fontSize: 22,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w600),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: (_strength + 1) / 5,
                            minHeight: 8,
                            color: colors[_strength],
                            backgroundColor:
                                colors[_strength].withValues(alpha: 0.15),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(labels[_strength],
                          style: TextStyle(
                              color: colors[_strength],
                              fontWeight: FontWeight.w600)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _generate,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Generate'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _copyPassword,
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('Copy'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text('Length: ${_length.round()}',
              style: Theme.of(context).textTheme.titleMedium),
          Slider(
            value: _length,
            min: 4,
            max: 40,
            divisions: 36,
            label: '${_length.round()}',
            onChanged: (v) => setState(() => _length = v),
            onChangeEnd: (_) => _generate(),
          ),
          SwitchListTile(
            title: const Text('Pronounceable'),
            subtitle: const Text('Easier to remember & type'),
            value: _pronounceable,
            onChanged: (v) {
              setState(() => _pronounceable = v);
              _generate();
            },
          ),
          _toggle('Uppercase (A-Z)', _upper, (v) => _upper = v),
          _toggle('Lowercase (a-z)', _lower, (v) => _lower = v),
          _toggle('Digits (0-9)', _digits, (v) => _digits = v),
          if (!_pronounceable)
            _toggle('Symbols (!@#…)', _symbols, (v) => _symbols = v),
        ],
      ),
    );
  }

  Widget _toggle(String title, bool value, ValueChanged<bool> onChanged) {
    return CheckboxListTile(
      title: Text(title),
      value: value,
      controlAffinity: ListTileControlAffinity.leading,
      onChanged: (v) {
        setState(() => onChanged(v ?? false));
        _generate();
      },
    );
  }
}
