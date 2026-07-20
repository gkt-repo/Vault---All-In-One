import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/db/dao.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/settings/settings_provider.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/widgets/empty_state.dart';

class Vehicle {
  final String id;
  String name;
  String? plate;
  int? insuranceExpiry;
  int createdAt;
  Vehicle({
    String? id,
    required this.name,
    this.plate,
    this.insuranceExpiry,
    int? createdAt,
  })  : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;
  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'plate': plate,
        'insuranceExpiry': insuranceExpiry,
        'createdAt': createdAt,
      };
  factory Vehicle.fromMap(Map<String, Object?> m) => Vehicle(
        id: m['id'] as String,
        name: m['name'] as String,
        plate: m['plate'] as String?,
        insuranceExpiry: m['insuranceExpiry'] as int?,
        createdAt: m['createdAt'] as int,
      );
}

class FuelEntry {
  final String id;
  String vehicleId;
  int date;
  double? odometer;
  double? liters;
  double? cost;
  FuelEntry({
    String? id,
    required this.vehicleId,
    required this.date,
    this.odometer,
    this.liters,
    this.cost,
  }) : id = id ?? newId();
  Map<String, Object?> toMap() => {
        'id': id,
        'vehicleId': vehicleId,
        'date': date,
        'odometer': odometer,
        'liters': liters,
        'cost': cost,
      };
  factory FuelEntry.fromMap(Map<String, Object?> m) => FuelEntry(
        id: m['id'] as String,
        vehicleId: m['vehicleId'] as String,
        date: m['date'] as int,
        odometer: (m['odometer'] as num?)?.toDouble(),
        liters: (m['liters'] as num?)?.toDouble(),
        cost: (m['cost'] as num?)?.toDouble(),
      );
}

class ServiceEntry {
  final String id;
  String vehicleId;
  int date;
  String title;
  double? odometer;
  double? cost;
  String? note;
  ServiceEntry({
    String? id,
    required this.vehicleId,
    required this.date,
    required this.title,
    this.odometer,
    this.cost,
    this.note,
  }) : id = id ?? newId();
  Map<String, Object?> toMap() => {
        'id': id,
        'vehicleId': vehicleId,
        'date': date,
        'title': title,
        'odometer': odometer,
        'cost': cost,
        'note': note,
      };
  factory ServiceEntry.fromMap(Map<String, Object?> m) => ServiceEntry(
        id: m['id'] as String,
        vehicleId: m['vehicleId'] as String,
        date: m['date'] as int,
        title: m['title'] as String,
        odometer: (m['odometer'] as num?)?.toDouble(),
        cost: (m['cost'] as num?)?.toDouble(),
        note: m['note'] as String?,
      );
}

final _vehicleDao =
    Dao<Vehicle>('vehicle', toMap: (v) => v.toMap(), fromMap: Vehicle.fromMap);
final _fuelDao = Dao<FuelEntry>('fuel_entry',
    toMap: (f) => f.toMap(), fromMap: FuelEntry.fromMap);
final _serviceDao = Dao<ServiceEntry>('service_entry',
    toMap: (s) => s.toMap(), fromMap: ServiceEntry.fromMap);

class VehicleScreen extends StatefulWidget {
  const VehicleScreen({super.key});
  @override
  State<VehicleScreen> createState() => _VehicleScreenState();
}

class _VehicleScreenState extends State<VehicleScreen> {
  List<Vehicle> _vehicles = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _vehicles = await _vehicleDao.all(orderBy: 'createdAt');
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _confirmDeleteVehicle(Vehicle v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete vehicle?'),
        content: Text('"${v.name}" and all its fuel and service records '
            'will be permanently deleted.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await NotificationService.instance.cancel(_insuranceNotifId(v.id));
    await _vehicleDao.delete(v.id);
    await _fuelDao.deleteWhere('vehicleId = ?', [v.id]);
    await _serviceDao.deleteWhere('vehicleId = ?', [v.id]);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Vehicle Log')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _vehicleDialog(),
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _vehicles.isEmpty
              ? const EmptyState(
                  icon: Icons.directions_car_outlined,
                  title: 'No vehicles',
                  subtitle: 'Add a vehicle to track fuel and service.')
              : ListView(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
                  children: _vehicles.map((v) {
                    final ins = v.insuranceExpiry != null
                        ? DateTime.fromMillisecondsSinceEpoch(v.insuranceExpiry!)
                        : null;
                    return ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.directions_car)),
                      title: Text(v.name),
                      subtitle: Text([
                        if (v.plate != null && v.plate!.isNotEmpty) v.plate,
                        if (ins != null) 'Insurance ${Fmt.relativeDays(ins)}',
                      ].join(' • ')),
                      trailing: PopupMenuButton<String>(
                        onSelected: (choice) async {
                          if (choice == 'edit') {
                            _vehicleDialog(existing: v);
                          } else if (choice == 'delete') {
                            _confirmDeleteVehicle(v);
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'edit', child: Text('Edit')),
                          PopupMenuItem(value: 'delete', child: Text('Delete')),
                        ],
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => _VehicleDetail(vehicle: v)),
                      ),
                      onLongPress: () => _vehicleDialog(existing: v),
                    );
                  }).toList(),
                ),
    );
  }

  // Deterministic notification id for a vehicle's insurance reminder, derived
  // the same way NotificationService derives ids from an idSeed so it can be
  // cancelled without persisting a separate notifId column.
  int _insuranceNotifId(String vehicleId) =>
      'vehicle-ins-$vehicleId'.hashCode & 0x7fffffff;

  Future<void> _vehicleDialog({Vehicle? existing}) async {
    final name = TextEditingController(text: existing?.name ?? '');
    final plate = TextEditingController(text: existing?.plate ?? '');
    DateTime? insurance = existing?.insuranceExpiry != null
        ? DateTime.fromMillisecondsSinceEpoch(existing!.insuranceExpiry!)
        : null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: Text(existing == null ? 'New vehicle' : 'Edit vehicle'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: name,
                  autofocus: true,
                  decoration:
                      const InputDecoration(labelText: 'Name (e.g. My Car)')),
              const SizedBox(height: 8),
              TextField(
                  controller: plate,
                  decoration:
                      const InputDecoration(labelText: 'Plate (optional)')),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(insurance != null
                        ? 'Insurance expires: ${Fmt.date(insurance!)}'
                        : 'Insurance expiry (optional)'),
                  ),
                  if (insurance != null)
                    IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () => setDialog(() => insurance = null),
                    ),
                  TextButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: insurance ?? DateTime.now(),
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) setDialog(() => insurance = picked);
                    },
                    child: Text(insurance != null ? 'Change' : 'Set'),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(existing == null ? 'Add' : 'Save')),
          ],
        ),
      ),
    );
    if (ok == true && name.text.trim().isNotEmpty) {
      final vehicle = existing == null
          ? Vehicle(
              name: name.text.trim(),
              plate: plate.text.trim(),
              insuranceExpiry: insurance?.millisecondsSinceEpoch,
            )
          : (existing
            ..name = name.text.trim()
            ..plate = plate.text.trim()
            ..insuranceExpiry = insurance?.millisecondsSinceEpoch);
      await _vehicleDao.upsert(vehicle);
      await _scheduleInsuranceReminder(vehicle, insurance);
      _load();
    }
  }

  // Schedules (or clears) an insurance-expiry reminder, fired 7 days before the
  // expiry date at 9am. Cancels any prior reminder for this vehicle first.
  Future<void> _scheduleInsuranceReminder(Vehicle v, DateTime? expiry) async {
    await NotificationService.instance.cancel(_insuranceNotifId(v.id));
    if (expiry == null) return;
    final remindOn = DateTime(expiry.year, expiry.month, expiry.day, 9)
        .subtract(const Duration(days: 7));
    await NotificationService.instance.schedule(
      title: 'Insurance expiring: ${v.name}',
      body: 'Insurance for ${v.name} expires on ${Fmt.date(expiry)}.',
      when: remindOn,
      idSeed: 'vehicle-ins-${v.id}',
    );
  }
}

class _VehicleDetail extends StatefulWidget {
  final Vehicle vehicle;
  const _VehicleDetail({required this.vehicle});
  @override
  State<_VehicleDetail> createState() => _VehicleDetailState();
}

class _VehicleDetailState extends State<_VehicleDetail> {
  List<FuelEntry> _fuel = [];
  List<ServiceEntry> _service = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _fuel = await _fuelDao.all(
        where: 'vehicleId = ?', whereArgs: [widget.vehicle.id], orderBy: 'date DESC');
    _service = await _serviceDao.all(
        where: 'vehicleId = ?', whereArgs: [widget.vehicle.id], orderBy: 'date DESC');
    if (!mounted) return;
    setState(() {});
  }

  double get _fuelCost => _fuel.fold(0.0, (a, f) => a + (f.cost ?? 0));
  double get _serviceCost => _service.fold(0.0, (a, s) => a + (s.cost ?? 0));

  // Average mileage from consecutive odometer readings.
  double? get _avgMileage {
    final withOdo = _fuel.where((f) => f.odometer != null && f.liters != null).toList()
      ..sort((a, b) => a.odometer!.compareTo(b.odometer!));
    if (withOdo.length < 2) return null;
    final distance = withOdo.last.odometer! - withOdo.first.odometer!;
    final liters = withOdo.skip(1).fold(0.0, (a, f) => a + (f.liters ?? 0));
    if (liters <= 0) return null;
    return distance / liters;
  }

  @override
  Widget build(BuildContext context) {
    final cur = context.watch<SettingsProvider>().currency;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.vehicle.name),
          bottom: const TabBar(tabs: [
            Tab(text: 'Fuel', icon: Icon(Icons.local_gas_station)),
            Tab(text: 'Service', icon: Icon(Icons.build)),
          ]),
        ),
        floatingActionButton: Builder(
          builder: (context) => FloatingActionButton(
            onPressed: () {
              if (DefaultTabController.of(context).index == 0) {
                _addFuel();
              } else {
                _addService();
              }
            },
            child: const Icon(Icons.add),
          ),
        ),
        body: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.4),
              child: Wrap(
                alignment: WrapAlignment.spaceAround,
                spacing: 16,
                children: [
                  _stat('Fuel cost', Fmt.money(_fuelCost, cur)),
                  _stat('Service cost', Fmt.money(_serviceCost, cur)),
                  _stat('Total', Fmt.money(_fuelCost + _serviceCost, cur)),
                  _stat('Avg mileage',
                      _avgMileage != null ? _avgMileage!.toStringAsFixed(1) : '—'),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _fuel.isEmpty
                      ? const EmptyState(
                          icon: Icons.local_gas_station_outlined,
                          title: 'No fuel entries',
                          subtitle: 'Log refuels to track mileage & cost.')
                      : ListView(
                          children: _fuel
                              .map((f) => ListTile(
                                    leading: const Icon(Icons.local_gas_station),
                                    title: Text(
                                        '${f.liters ?? 0} units • ${Fmt.money(f.cost ?? 0, cur)}'),
                                    subtitle: Text([
                                      Fmt.date(DateTime.fromMillisecondsSinceEpoch(f.date)),
                                      if (f.odometer != null) '${f.odometer} km',
                                    ].join(' • ')),
                                    trailing: IconButton(
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: () async {
                                        final messenger =
                                            ScaffoldMessenger.of(context);
                                        await _fuelDao.delete(f.id);
                                        _load();
                                        messenger
                                          ..hideCurrentSnackBar()
                                          ..showSnackBar(SnackBar(
                                            content: const Text(
                                                'Fuel entry deleted'),
                                            action: SnackBarAction(
                                              label: 'Undo',
                                              onPressed: () async {
                                                await _fuelDao.upsert(f);
                                                _load();
                                              },
                                            ),
                                          ));
                                      },
                                    ),
                                  ))
                              .toList(),
                        ),
                  _service.isEmpty
                      ? const EmptyState(
                          icon: Icons.build_outlined,
                          title: 'No service records',
                          subtitle: 'Log services and repairs here.')
                      : ListView(
                          children: _service
                              .map((s) => ListTile(
                                    leading: const Icon(Icons.build),
                                    title: Text(s.title),
                                    subtitle: Text([
                                      Fmt.date(DateTime.fromMillisecondsSinceEpoch(s.date)),
                                      if (s.odometer != null) '${s.odometer} km',
                                      if (s.note != null && s.note!.isNotEmpty) s.note,
                                    ].join(' • ')),
                                    trailing: Text(Fmt.money(s.cost ?? 0, cur),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold)),
                                  ))
                              .toList(),
                        ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, String value) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(value,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      );

  Future<void> _addFuel() async {
    final odo = TextEditingController();
    final liters = TextEditingController();
    final cost = TextEditingController();
    var date = DateTime.now();
    final ok = await _entrySheet(
      title: 'Add fuel',
      fields: [
        _NumField('Odometer (km)', odo),
        _NumField('Liters / units', liters),
        _NumField('Cost', cost),
      ],
      onDate: (d) => date = d,
      getDate: () => date,
    );
    if (ok == true) {
      await _fuelDao.upsert(FuelEntry(
        vehicleId: widget.vehicle.id,
        date: date.millisecondsSinceEpoch,
        odometer: double.tryParse(odo.text),
        liters: double.tryParse(liters.text),
        cost: double.tryParse(cost.text),
      ));
      _load();
    }
  }

  Future<void> _addService() async {
    final title = TextEditingController();
    final odo = TextEditingController();
    final cost = TextEditingController();
    final note = TextEditingController();
    var date = DateTime.now();
    final ok = await _entrySheet(
      title: 'Add service',
      fields: [
        _NumField('Service title', title, isText: true),
        _NumField('Odometer (km)', odo),
        _NumField('Cost', cost),
        _NumField('Note', note, isText: true),
      ],
      onDate: (d) => date = d,
      getDate: () => date,
    );
    if (ok == true && title.text.trim().isNotEmpty) {
      await _serviceDao.upsert(ServiceEntry(
        vehicleId: widget.vehicle.id,
        date: date.millisecondsSinceEpoch,
        title: title.text.trim(),
        odometer: double.tryParse(odo.text),
        cost: double.tryParse(cost.text),
        note: note.text.trim(),
      ));
      _load();
    }
  }

  Future<bool?> _entrySheet({
    required String title,
    required List<_NumField> fields,
    required ValueChanged<DateTime> onDate,
    required DateTime Function() getDate,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 8,
            bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              for (final f in fields) ...[
                TextField(
                  controller: f.controller,
                  keyboardType: f.isText
                      ? TextInputType.text
                      : const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: f.label),
                ),
                const SizedBox(height: 12),
              ],
              Row(
                children: [
                  Expanded(child: Text('Date: ${Fmt.date(getDate())}')),
                  TextButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: getDate(),
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) setSheet(() => onDate(picked));
                    },
                    child: const Text('Change'),
                  ),
                ],
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NumField {
  final String label;
  final TextEditingController controller;
  final bool isText;
  _NumField(this.label, this.controller, {this.isText = false});
}
