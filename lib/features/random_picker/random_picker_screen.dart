import 'dart:math';

import 'package:flutter/material.dart';

class RandomPickerScreen extends StatefulWidget {
  const RandomPickerScreen({super.key});

  @override
  State<RandomPickerScreen> createState() => _RandomPickerScreenState();
}

class _RandomPickerScreenState extends State<RandomPickerScreen>
    with SingleTickerProviderStateMixin {
  final _rng = Random();

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Random Picker'),
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: 'Names', icon: Icon(Icons.people_rounded)),
              Tab(text: 'Dice', icon: Icon(Icons.casino_rounded)),
              Tab(text: 'Coin', icon: Icon(Icons.monetization_on_rounded)),
              Tab(text: 'Number', icon: Icon(Icons.numbers_rounded)),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _NamePicker(rng: _rng),
            _DicePicker(rng: _rng),
            _CoinPicker(rng: _rng),
            _NumberPicker(rng: _rng),
          ],
        ),
      ),
    );
  }
}

class _NamePicker extends StatefulWidget {
  final Random rng;
  const _NamePicker({required this.rng});

  @override
  State<_NamePicker> createState() => _NamePickerState();
}

class _NamePickerState extends State<_NamePicker> {
  final _controller = TextEditingController();
  String? _picked;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          TextField(
            controller: _controller,
            maxLines: 5,
            decoration: const InputDecoration(
              labelText: 'One name per line',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () {
              final names = _controller.text
                  .split('\n')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();
              if (names.isEmpty) return;
              setState(() => _picked = names[widget.rng.nextInt(names.length)]);
            },
            icon: const Icon(Icons.shuffle_rounded),
            label: const Text('Pick one'),
          ),
          const SizedBox(height: 24),
          if (_picked != null)
            Text(_picked!,
                style: Theme.of(context)
                    .textTheme
                    .headlineMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}

class _DicePicker extends StatefulWidget {
  final Random rng;
  const _DicePicker({required this.rng});

  @override
  State<_DicePicker> createState() => _DicePickerState();
}

class _DicePickerState extends State<_DicePicker> {
  int _sides = 6;
  int _count = 1;
  List<int> _values = [1];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: _sides,
                  decoration: const InputDecoration(labelText: 'Sides'),
                  items: [4, 6, 8, 10, 12, 20]
                      .map((s) => DropdownMenuItem(value: s, child: Text('d$s')))
                      .toList(),
                  onChanged: (v) => setState(() => _sides = v ?? 6),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: _count,
                  decoration: const InputDecoration(labelText: 'Dice'),
                  items: [1, 2, 3, 4, 5]
                      .map((s) => DropdownMenuItem(value: s, child: Text('$s')))
                      .toList(),
                  onChanged: (v) => setState(() => _count = v ?? 1),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.center,
            children: _values
                .map((v) => Container(
                      width: 64,
                      height: 64,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text('$v',
                          style: const TextStyle(
                              fontSize: 28, fontWeight: FontWeight.bold)),
                    ))
                .toList(),
          ),
          const SizedBox(height: 12),
          Text('Total: ${_values.fold(0, (a, b) => a + b)}',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: () => setState(() => _values = List.generate(
                _count, (_) => widget.rng.nextInt(_sides) + 1)),
            icon: const Icon(Icons.casino_rounded),
            label: const Text('Roll'),
          ),
        ],
      ),
    );
  }
}

class _CoinPicker extends StatefulWidget {
  final Random rng;
  const _CoinPicker({required this.rng});

  @override
  State<_CoinPicker> createState() => _CoinPickerState();
}

class _CoinPickerState extends State<_CoinPicker>
    with SingleTickerProviderStateMixin {
  String _result = 'Heads';
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final Animation<double> _flip = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  bool get _isFlipping => _controller.isAnimating;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _flipCoin() {
    if (_isFlipping) return;
    final next = widget.rng.nextBool() ? 'Heads' : 'Tails';
    _controller.forward(from: 0).whenComplete(() {
      if (!mounted) return;
      setState(() => _result = next);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedBuilder(
            animation: _flip,
            builder: (context, child) {
              // Full rotations while flipping, landing flat at the end.
              final angle = _flip.value * pi * 6;
              final showBack = (_flip.value * 6).floor().isOdd;
              final face = _isFlipping
                  ? (showBack ? (_result == 'Heads' ? 'T' : 'H') : (_result == 'Heads' ? 'H' : 'T'))
                  : (_result == 'Heads' ? 'H' : 'T');
              return Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.002)
                  ..rotateY(angle),
                child: Container(
                  width: 120,
                  height: 120,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.amber.shade600,
                  ),
                  child: Text(face,
                      style: const TextStyle(
                          fontSize: 48,
                          color: Colors.white,
                          fontWeight: FontWeight.bold)),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          Text(_result, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _flipCoin,
            icon: const Icon(Icons.flip_rounded),
            label: const Text('Flip coin'),
          ),
        ],
      ),
    );
  }
}

class _NumberPicker extends StatefulWidget {
  final Random rng;
  const _NumberPicker({required this.rng});

  @override
  State<_NumberPicker> createState() => _NumberPickerState();
}

class _NumberPickerState extends State<_NumberPicker> {
  final _min = TextEditingController(text: '1');
  final _max = TextEditingController(text: '100');
  int? _value;

  @override
  void dispose() {
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _min,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Min'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _max,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Max'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          if (_value != null)
            Text('$_value',
                style: Theme.of(context)
                    .textTheme
                    .displaySmall
                    ?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: () {
              final lo = int.tryParse(_min.text.trim()) ?? 0;
              final hi = int.tryParse(_max.text.trim()) ?? 100;
              if (hi < lo) return;
              final span = hi - lo + 1;
              if (span <= 0 || span > 0xFFFFFFFF) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Range must be within 4,294,967,295 numbers'),
                  ),
                );
                return;
              }
              setState(() => _value = lo + widget.rng.nextInt(span));
            },
            icon: const Icon(Icons.shuffle_rounded),
            label: const Text('Generate'),
          ),
        ],
      ),
    );
  }
}
