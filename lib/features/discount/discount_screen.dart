import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/settings/settings_provider.dart';
import '../../core/utils/format.dart';

class DiscountScreen extends StatefulWidget {
  const DiscountScreen({super.key});

  @override
  State<DiscountScreen> createState() => _DiscountScreenState();
}

class _DiscountScreenState extends State<DiscountScreen> {
  final _price = TextEditingController(text: '1000');
  final List<TextEditingController> _discounts = [
    TextEditingController(text: '10'),
  ];
  final _gst = TextEditingController(text: '18');
  bool _gstAfter = true;

  @override
  void dispose() {
    _price.dispose();
    for (final c in _discounts) {
      c.dispose();
    }
    _gst.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cur = context.watch<SettingsProvider>().currency;
    var price = double.tryParse(_price.text) ?? 0;
    final original = price;
    for (final d in _discounts) {
      final pct = double.tryParse(d.text) ?? 0;
      price -= price * pct / 100;
    }
    final afterDiscount = price;
    final gstPct = double.tryParse(_gst.text) ?? 0;
    final gstAmount = (_gstAfter ? afterDiscount : original) * gstPct / 100;
    final finalPrice = afterDiscount + gstAmount;
    final saved = original - afterDiscount;

    return Scaffold(
      appBar: AppBar(title: const Text('Discount Calculator')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _price,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
                labelText: 'Original price',
                prefixIcon: Icon(Icons.sell_rounded)),
          ),
          const SizedBox(height: 16),
          Text('Discounts (%)', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (var i = 0; i < _discounts.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _discounts[i],
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: 'Discount ${i + 1} (%)',
                        prefixIcon: const Icon(Icons.percent_rounded),
                      ),
                    ),
                  ),
                  if (_discounts.length > 1)
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () =>
                          setState(() => _discounts.removeAt(i).dispose()),
                    ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(
                  () => _discounts.add(TextEditingController(text: '0'))),
              icon: const Icon(Icons.add),
              label: const Text('Add another discount'),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _gst,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
                labelText: 'GST / Tax (%)',
                prefixIcon: Icon(Icons.receipt_rounded)),
          ),
          SwitchListTile(
            title: const Text('Apply tax after discount'),
            value: _gstAfter,
            onChanged: (v) => setState(() => _gstAfter = v),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  _row('After discount', Fmt.money(afterDiscount, cur)),
                  _row('You save', Fmt.money(saved, cur)),
                  _row('Tax', Fmt.money(gstAmount, cur)),
                  const Divider(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Final price',
                          style: Theme.of(context).textTheme.titleMedium),
                      Text(Fmt.money(finalPrice, cur),
                          style: Theme.of(context)
                              .textTheme
                              .titleLarge
                              ?.copyWith(fontWeight: FontWeight.bold)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [Text(label), Text(value)],
        ),
      );
}
