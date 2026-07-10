import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/settings/settings_provider.dart';
import '../../core/utils/format.dart';

class FuelScreen extends StatefulWidget {
  const FuelScreen({super.key});

  @override
  State<FuelScreen> createState() => _FuelScreenState();
}

class _FuelScreenState extends State<FuelScreen> {
  final _distance = TextEditingController(text: '300');
  final _mileage = TextEditingController(text: '18');
  final _price = TextEditingController(text: '105');
  final _people = TextEditingController(text: '1');

  @override
  void dispose() {
    _distance.dispose();
    _mileage.dispose();
    _price.dispose();
    _people.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cur = context.watch<SettingsProvider>().currency;
    final distance = double.tryParse(_distance.text) ?? 0;
    final mileage = double.tryParse(_mileage.text) ?? 0;
    final price = double.tryParse(_price.text) ?? 0;
    final people = (int.tryParse(_people.text) ?? 1).clamp(1, 100);

    final fuelNeeded = mileage > 0 ? distance / mileage : 0;
    final totalCost = fuelNeeded * price;
    final perPerson = totalCost / people;

    return Scaffold(
      appBar: AppBar(title: const Text('Fuel Cost Calculator')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _field(_distance, 'Distance (km)', Icons.route_rounded),
          const SizedBox(height: 12),
          _field(_mileage, 'Mileage (km per liter/unit)', Icons.speed_rounded),
          const SizedBox(height: 12),
          _field(_price, 'Fuel price (per liter/unit)',
              Icons.local_gas_station_rounded),
          const SizedBox(height: 12),
          _field(_people, 'Split between (people)', Icons.people_rounded),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Text('Total trip cost',
                      style: Theme.of(context).textTheme.labelLarge),
                  const SizedBox(height: 6),
                  Text(Fmt.money(totalCost, cur),
                      style: Theme.of(context)
                          .textTheme
                          .headlineMedium
                          ?.copyWith(fontWeight: FontWeight.bold)),
                  const Divider(height: 28),
                  _row('Fuel needed', '${Fmt.qty(fuelNeeded)} units'),
                  _row('Cost per person', Fmt.money(perPerson, cur)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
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
