import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/settings/settings_provider.dart';
import '../../core/utils/format.dart';

class EmiScreen extends StatefulWidget {
  const EmiScreen({super.key});

  @override
  State<EmiScreen> createState() => _EmiScreenState();
}

class _EmiScreenState extends State<EmiScreen> {
  final _amount = TextEditingController(text: '500000');
  final _rate = TextEditingController(text: '9.5');
  final _months = TextEditingController(text: '60');

  @override
  void dispose() {
    _amount.dispose();
    _rate.dispose();
    _months.dispose();
    super.dispose();
  }

  double get _p => double.tryParse(_amount.text) ?? 0;
  double get _r => (double.tryParse(_rate.text) ?? 0) / 12 / 100;
  int get _n => int.tryParse(_months.text) ?? 0;

  double get _emi {
    if (_p <= 0 || _n <= 0) return 0;
    if (_r == 0) return _p / _n;
    final pow = _powd(1 + _r, _n);
    return _p * _r * pow / (pow - 1);
  }

  double _powd(double base, int exp) => pow(base, exp).toDouble();

  @override
  Widget build(BuildContext context) {
    final cur = context.watch<SettingsProvider>().currency;
    final emi = _emi;
    final total = emi * _n;
    final interest = total - _p;

    return Scaffold(
      appBar: AppBar(title: const Text('EMI Calculator')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _field(_amount, 'Loan amount', Icons.attach_money_rounded),
          const SizedBox(height: 12),
          _field(_rate, 'Interest rate (% per year)', Icons.percent_rounded),
          const SizedBox(height: 12),
          _field(_months, 'Tenure (months)', Icons.schedule_rounded),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Text('Monthly EMI',
                      style: Theme.of(context).textTheme.labelLarge),
                  const SizedBox(height: 6),
                  Text(Fmt.money(emi, cur),
                      style: Theme.of(context)
                          .textTheme
                          .headlineMedium
                          ?.copyWith(fontWeight: FontWeight.bold)),
                  const Divider(height: 28),
                  _row('Principal', Fmt.money(_p, cur)),
                  _row('Total interest', Fmt.money(interest, cur)),
                  _row('Total payable', Fmt.money(total, cur)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('Amortization schedule',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ..._schedule(cur, emi),
        ],
      ),
    );
  }

  List<Widget> _schedule(String cur, double emi) {
    if (emi <= 0) return [const Text('Enter valid values to see the schedule.')];
    var balance = _p;
    final rows = <Widget>[];
    for (var m = 1; m <= _n && m <= 360; m++) {
      final interest = balance * _r;
      final principal = emi - interest;
      balance = (balance - principal).clamp(0, double.infinity);
      rows.add(ListTile(
        dense: true,
        leading: CircleAvatar(radius: 14, child: Text('$m', style: const TextStyle(fontSize: 11))),
        title: Text('Principal ${Fmt.money(principal, cur)}  •  Interest ${Fmt.money(interest, cur)}'),
        subtitle: Text('Balance ${Fmt.money(balance, cur)}'),
      ));
    }
    return rows;
  }

  Widget _field(TextEditingController c, String label, IconData icon) {
    return TextField(
      controller: c,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
    );
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [Text(label), Text(value, style: const TextStyle(fontWeight: FontWeight.w600))],
        ),
      );
}
