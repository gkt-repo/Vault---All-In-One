import 'package:flutter/material.dart';

class _Unit {
  final String name;
  final double toBase; // multiply value by this to get base unit
  const _Unit(this.name, this.toBase);
}

class _Category {
  final String name;
  final IconData icon;
  final List<_Unit> units;
  const _Category(this.name, this.icon, this.units);
}

const _categories = <_Category>[
  _Category('Length', Icons.straighten, [
    _Unit('Meter', 1),
    _Unit('Kilometer', 1000),
    _Unit('Centimeter', 0.01),
    _Unit('Millimeter', 0.001),
    _Unit('Mile', 1609.344),
    _Unit('Yard', 0.9144),
    _Unit('Foot', 0.3048),
    _Unit('Inch', 0.0254),
  ]),
  _Category('Weight', Icons.scale, [
    _Unit('Kilogram', 1),
    _Unit('Gram', 0.001),
    _Unit('Milligram', 0.000001),
    _Unit('Tonne', 1000),
    _Unit('Pound', 0.45359237),
    _Unit('Ounce', 0.0283495231),
  ]),
  _Category('Area', Icons.crop_square, [
    _Unit('Square meter', 1),
    _Unit('Square km', 1000000),
    _Unit('Hectare', 10000),
    _Unit('Acre', 4046.8564224),
    _Unit('Square foot', 0.09290304),
  ]),
  _Category('Volume', Icons.local_drink, [
    _Unit('Liter', 1),
    _Unit('Milliliter', 0.001),
    _Unit('Cubic meter', 1000),
    _Unit('Gallon (US)', 3.785411784),
    _Unit('Cup (US)', 0.2365882365),
  ]),
  _Category('Speed', Icons.speed, [
    _Unit('m/s', 1),
    _Unit('km/h', 0.277777778),
    _Unit('mph', 0.44704),
    _Unit('Knot', 0.514444444),
  ]),
  _Category('Data', Icons.data_usage, [
    _Unit('Byte', 1),
    _Unit('Kilobyte', 1024),
    _Unit('Megabyte', 1048576),
    _Unit('Gigabyte', 1073741824),
    _Unit('Terabyte', 1099511627776),
  ]),
];

class UnitConverterScreen extends StatefulWidget {
  const UnitConverterScreen({super.key});

  @override
  State<UnitConverterScreen> createState() => _UnitConverterScreenState();
}

class _UnitConverterScreenState extends State<UnitConverterScreen> {
  int _cat = 0;
  int _from = 0;
  int _to = 1;
  final _controller = TextEditingController(text: '1');

  double _convert(double value, _Unit from, _Unit to) =>
      value * from.toBase / to.toBase;

  @override
  Widget build(BuildContext context) {
    final cats = [
      ..._categories,
      const _Category('Temperature', Icons.thermostat, [
        _Unit('Celsius', 1),
        _Unit('Fahrenheit', 1),
        _Unit('Kelvin', 1),
      ]),
    ];
    final cat = cats[_cat];
    final input = double.tryParse(_controller.text) ?? 0;
    final isTemp = cat.name == 'Temperature';
    final result = isTemp
        ? _convertTemp(input, cat.units[_from].name, cat.units[_to].name)
        : _convert(input, cat.units[_from], cat.units[_to]);

    return Scaffold(
      appBar: AppBar(title: const Text('Unit Converter')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SizedBox(
            height: 44,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: cats.length,
              separatorBuilder: (context, index) => const SizedBox(width: 8),
              itemBuilder: (_, i) => ChoiceChip(
                avatar: Icon(cats[i].icon, size: 18),
                label: Text(cats[i].name),
                selected: _cat == i,
                onSelected: (_) => setState(() {
                  _cat = i;
                  _from = 0;
                  _to = 1;
                }),
              ),
            ),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _controller,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true, signed: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Value'),
          ),
          const SizedBox(height: 16),
          _unitDropdown('From', cat, _from, (v) => setState(() => _from = v)),
          Center(
            child: IconButton(
              icon: const Icon(Icons.swap_vert_rounded),
              onPressed: () => setState(() {
                final t = _from;
                _from = _to;
                _to = t;
              }),
            ),
          ),
          _unitDropdown('To', cat, _to, (v) => setState(() => _to = v)),
          const SizedBox(height: 24),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Text('Result',
                      style: Theme.of(context).textTheme.labelMedium),
                  const SizedBox(height: 6),
                  Text(
                    _trim(result),
                    style: Theme.of(context)
                        .textTheme
                        .headlineMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  Text(cat.units[_to].name),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _unitDropdown(
      String label, _Category cat, int value, ValueChanged<int> onChanged) {
    return DropdownButtonFormField<int>(
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      items: [
        for (var i = 0; i < cat.units.length; i++)
          DropdownMenuItem(value: i, child: Text(cat.units[i].name)),
      ],
      onChanged: (v) => onChanged(v ?? 0),
    );
  }

  double _convertTemp(double v, String from, String to) {
    double c;
    switch (from) {
      case 'Fahrenheit':
        c = (v - 32) * 5 / 9;
        break;
      case 'Kelvin':
        c = v - 273.15;
        break;
      default:
        c = v;
    }
    switch (to) {
      case 'Fahrenheit':
        return c * 9 / 5 + 32;
      case 'Kelvin':
        return c + 273.15;
      default:
        return c;
    }
  }

  String _trim(double v) {
    if (v == v.roundToDouble()) return v.toStringAsFixed(0);
    return v.toStringAsFixed(6).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
}
