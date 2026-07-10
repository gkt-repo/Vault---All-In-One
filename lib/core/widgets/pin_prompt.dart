import 'package:flutter/material.dart';

import '../vault/pin_lock.dart';

/// Prompt the user for the current space's app PIN and verify it against the
/// rate-limited [PinLock]. Returns true only when the PIN is correct. Handles
/// the escalating lockout inline (showing how long to wait) so callers just
/// branch on the boolean.
Future<bool> promptForPin(BuildContext context, {String title = 'Enter PIN'}) async {
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PinPromptDialog(title: title),
  );
  return ok == true;
}

class _PinPromptDialog extends StatefulWidget {
  const _PinPromptDialog({required this.title});
  final String title;

  @override
  State<_PinPromptDialog> createState() => _PinPromptDialogState();
}

class _PinPromptDialogState extends State<_PinPromptDialog> {
  final _controller = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await PinLock.instance.verify(_controller.text);
    if (!mounted) return;
    switch (result.status) {
      case PinStatus.ok:
        Navigator.pop(context, true);
        return;
      case PinStatus.notSet:
        Navigator.pop(context, false);
        return;
      case PinStatus.lockedOut:
        setState(() {
          _busy = false;
          _error = 'Too many attempts. Try again in '
              '${_formatWait(result.retryAfter ?? Duration.zero)}.';
        });
        _controller.clear();
        return;
      case PinStatus.wrong:
        setState(() {
          _busy = false;
          _error = 'Wrong PIN';
        });
        _controller.clear();
        return;
    }
  }

  String _formatWait(Duration d) {
    final s = d.inSeconds;
    if (s < 60) return '${s < 1 ? 1 : s}s';
    final m = d.inMinutes;
    final rem = s % 60;
    return rem == 0 ? '${m}m' : '${m}m ${rem}s';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        obscureText: true,
        keyboardType: TextInputType.number,
        autofocus: true,
        enabled: !_busy,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: 'PIN',
          errorText: _error,
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: const Text('Unlock'),
        ),
      ],
    );
  }
}
