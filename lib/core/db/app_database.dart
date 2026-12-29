import 'package:sqflite_sqlcipher/sqflite.dart';

/// Holds the **currently unlocked space's** encrypted database.
///
/// Previously this opened one fixed plaintext file. It is now a *session
/// holder*: [openSpace] is called by the vault after a space is unlocked, and
/// the [database] getter hands every DAO the encrypted DB of whichever space is
/// active. Locking a space calls [close]. No feature or DAO code changed — they
/// still reach the DB lazily through `AppDatabase.instance.database`.
///
/// To add a new feature's table later, bump [_dbVersion] and add the
/// `CREATE TABLE` statement both to [_schemaV1]/[_createAll] (fresh installs)
/// and to the [_migrations] map keyed by the new version (existing installs).
/// Every space shares this identical schema; each just has its own file/key.
class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();

  static const int _dbVersion = 12;

  Database? _db;

  /// The active space's database. Throws if no space is unlocked — in normal
  /// flow every DB access happens after the auth gate has opened a space.
  Future<Database> get database async {
    final db = _db;
    if (db == null) {
      throw StateError('No active space: openSpace() has not been called');
    }
    return db;
  }

  /// Whether a space DB is currently open.
  bool get isOpen => _db != null;

  /// Open (creating if needed) the SQLCipher-encrypted database at [dbPath],
  /// unlocked with [key]. Replaces any previously open space.
  Future<void> openSpace(String dbPath, {required String key}) async {
    await close();
    _db = await openDatabase(
      dbPath,
      password: key,
      version: _dbVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await _createAll(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        for (var v = oldVersion + 1; v <= newVersion; v++) {
          final steps = _migrations[v];
          if (steps != null) {
            for (final sql in steps) {
              await db.execute(sql);
            }
          }
        }
      },
    );
  }

  /// Close the active space DB (called on lock / space switch).
  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  /// Runs for fresh installs — the union of every table the app uses.
  Future<void> _createAll(Database db) async {
    for (final sql in _schemaV1) {
      await db.execute(sql);
    }
  }

  /// Per-version upgrade steps for existing installs.
  static const Map<int, List<String>> _migrations = {
    // v2: per-space UI preferences (home tile order / hidden tools) moved out of
    // global shared_preferences into each space's own encrypted DB, so a space's
    // arrangement is private and the number of spaces is never revealed.
    2: [
      '''CREATE TABLE space_pref(
          key TEXT PRIMARY KEY,
          value TEXT
        )''',
    ],
    // v3: Document Organizer + File Organizer replaced by the Private Vault —
    // a single encrypted, PIN-locked file/folder store. Existing document
    // attachments are carried over as vault files (the `enc:` reference format
    // is identical, so no re-encryption is needed); metadata-only documents
    // (no attachment) have nothing to preserve as a "file" and are dropped.
    3: [
      '''CREATE TABLE vault_item(
          id TEXT PRIMARY KEY,
          parentId TEXT,
          name TEXT NOT NULL,
          isFolder INTEGER NOT NULL DEFAULT 0,
          ref TEXT,
          mime TEXT,
          size INTEGER,
          createdAt INTEGER NOT NULL
        )''',
      '''INSERT INTO vault_item (id, parentId, name, isFolder, ref, mime, size, createdAt)
          SELECT id, NULL, title, 0, filePath, NULL, NULL, createdAt
          FROM document WHERE filePath IS NOT NULL''',
      'DROP TABLE document',
    ],
    // v4: Bill Reminder payment history — every time a bill is marked paid (or a
    // repeating bill is advanced) we log a row here so the user can review when
    // and how much was paid/received, independent of the bill's current state.
    4: [
      '''CREATE TABLE bill_payment(
          id TEXT PRIMARY KEY,
          billId TEXT NOT NULL,
          name TEXT NOT NULL,
          type TEXT,
          amount REAL NOT NULL DEFAULT 0,
          paidAt INTEGER NOT NULL
        )''',
    ],
    // v5: link Bill Reminder to the Expense Tracker. `bill.walletId` lets each
    // bill pick which wallet it draws from/credits; `bill.expenseId` tracks the
    // outflow expense created immediately for an Amount Receivable entry (money
    // already handed out); `bill_payment.expenseId` tracks the expense/income
    // created when a bill is marked paid or a receivable is marked received.
    // Also renames the old "Udhar (owed to me)" bill type to "Amount
    // Receivable" so existing rows keep matching the app's special-cased logic.
    5: [
      'ALTER TABLE bill ADD COLUMN walletId TEXT',
      'ALTER TABLE bill ADD COLUMN expenseId TEXT',
      'ALTER TABLE bill_payment ADD COLUMN expenseId TEXT',
      '''UPDATE bill SET type = 'Amount Receivable'
          WHERE type = 'Udhar (owed to me)' ''',
      '''UPDATE bill_payment SET type = 'Amount Receivable'
          WHERE type = 'Udhar (owed to me)' ''',
    ],
    // v6: track which Expense Tracker categories are user-created vs the
    // built-in defaults seeded on first run, so only user-created ones can be
    // deleted from the UI. Existing rows default to 1 (deletable); for each
    // shipped default name only the *oldest* matching row is flipped back to
    // 0 — that's the seeded default itself, since defaults are seeded on
    // first run (before any user category exists) and weren't deletable
    // before this version. Matching on name alone would also lock a
    // same-named category the user created themselves (nothing prevents a
    // duplicate 'Food'), hence the MIN(rowid) per (type, name).
    6: [
      'ALTER TABLE category ADD COLUMN isCustom INTEGER NOT NULL DEFAULT 1',
      '''UPDATE category SET isCustom = 0 WHERE rowid IN (
          SELECT MIN(rowid) FROM category WHERE
            (type = 'expense' AND name IN ('Food','Transport','Shopping','Bills','Health','Other'))
            OR (type = 'income' AND name IN ('Salary','Business','Gift','Other'))
          GROUP BY type, name)''',
    ],
    // v7: Attendance Tracker — its own subject list (independent of the Study
    // Planner's `subject` table) and one row per class occurrence. `dateKey`
    // is the local calendar day as yyyyMMdd (e.g. 20260714), so a day's
    // identity never shifts with timezone changes; a subject may have several
    // entries on one day (two lectures, or a regular + an extra class).
    7: [
      '''CREATE TABLE att_subject(
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          color INTEGER,
          createdAt INTEGER NOT NULL
        )''',
      '''CREATE TABLE att_entry(
          id TEXT PRIMARY KEY,
          subjectId TEXT NOT NULL,
          dateKey INTEGER NOT NULL,
          status TEXT NOT NULL,
          createdAt INTEGER NOT NULL
        )''',
    ],
    // v8: Track bill reminder creation/merge events so added entries are
    // visible in history even when merged into an existing bill.
    8: [
      "ALTER TABLE bill_payment ADD COLUMN eventType TEXT NOT NULL DEFAULT 'payment'",
      'ALTER TABLE bill_payment ADD COLUMN dueDate INTEGER',
    ],
    // v9: Borrow / Lend replaces the older Amount Receivable/Renter labels
    // with clearer Borrow/Lend types and adds an optional note to bill-backed
    // reminders, including Borrow/Lend entries.
    9: [
      'ALTER TABLE bill ADD COLUMN note TEXT',
      '''UPDATE bill SET type = 'Lend'
          WHERE type = 'Amount Receivable' ''',
      '''UPDATE bill SET type = 'Lend'
          WHERE type = 'Renter' ''',
      '''UPDATE bill_payment SET type = 'Lend'
          WHERE type = 'Amount Receivable' ''',
      '''UPDATE bill_payment SET type = 'Lend'
          WHERE type = 'Renter' ''',
    ],
    // v10: Attendance Tracker — add scheduledDays column to att_subject so
    // subjects can be pinned to specific weekdays (1=Monday…7=Sunday).
    // An empty string means the subject appears every day (no restriction).
    10: [
      "ALTER TABLE att_subject ADD COLUMN scheduledDays TEXT NOT NULL DEFAULT ''",
    ],
    // v11: Add custom reminder date for bills.
    11: [
      'ALTER TABLE bill ADD COLUMN reminderDate INTEGER',
    ],
    // v12: Task Reminder — dedicated table for manually written task reminders
    // with exact future date+time notifications (kept separate from the
    // retired Daily Planner `task` table so old planner rows don't mix in).
    12: [
      '''CREATE TABLE task_reminder(
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          notes TEXT,
          remindAt INTEGER NOT NULL,
          done INTEGER NOT NULL DEFAULT 0,
          notifId INTEGER,
          createdAt INTEGER NOT NULL
        )''',
    ],
  };

  /// The complete schema at version 1.
  /// Tables from retired tools remain so upgrades and older backups preserve
  /// existing records, including references to encrypted media.
  static const List<String> _schemaV1 = [
    // ---- Expense Tracker (retired; kept for upgrades & backups) ----
    '''CREATE TABLE wallet(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        balance REAL NOT NULL DEFAULT 0,
        icon INTEGER,
        color INTEGER,
        createdAt INTEGER NOT NULL
      )''',
    '''CREATE TABLE category(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        icon INTEGER,
        color INTEGER,
        isCustom INTEGER NOT NULL DEFAULT 1
      )''',
    '''CREATE TABLE expense(
        id TEXT PRIMARY KEY,
        amount REAL NOT NULL,
        type TEXT NOT NULL,
        categoryId TEXT,
        walletId TEXT,
        note TEXT,
        date INTEGER NOT NULL
      )''',
    '''CREATE TABLE budget(
        id TEXT PRIMARY KEY,
        categoryId TEXT,
        amount REAL NOT NULL,
        month TEXT NOT NULL
      )''',

    // ---- Daily Planner ----
    '''CREATE TABLE task(
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        notes TEXT,
        done INTEGER NOT NULL DEFAULT 0,
        priority INTEGER NOT NULL DEFAULT 1,
        due INTEGER,
        remindAt INTEGER,
        createdAt INTEGER NOT NULL
      )''',
    '''CREATE TABLE daily_goal(
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        done INTEGER NOT NULL DEFAULT 0,
        date INTEGER NOT NULL
      )''',

    // ---- Notes ----
    '''CREATE TABLE note_folder(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        createdAt INTEGER NOT NULL
      )''',
    '''CREATE TABLE note(
        id TEXT PRIMARY KEY,
        title TEXT,
        body TEXT,
        folderId TEXT,
        favorite INTEGER NOT NULL DEFAULT 0,
        locked INTEGER NOT NULL DEFAULT 0,
        isChecklist INTEGER NOT NULL DEFAULT 0,
        color INTEGER,
        images TEXT,
        updatedAt INTEGER NOT NULL
      )''',

    // ---- Shopping List ----
    '''CREATE TABLE shopping_list(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        createdAt INTEGER NOT NULL
      )''',
    '''CREATE TABLE shopping_item(
        id TEXT PRIMARY KEY,
        listId TEXT NOT NULL,
        name TEXT NOT NULL,
        qty REAL NOT NULL DEFAULT 1,
        price REAL NOT NULL DEFAULT 0,
        category TEXT,
        checked INTEGER NOT NULL DEFAULT 0
      )''',

    // ---- QR history ----
    '''CREATE TABLE qr_history(
        id TEXT PRIMARY KEY,
        data TEXT NOT NULL,
        kind TEXT NOT NULL,
        createdAt INTEGER NOT NULL
      )''',

    // ---- Bill Reminder ----
    '''CREATE TABLE bill(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT,
        amount REAL NOT NULL DEFAULT 0,
        dueDate INTEGER NOT NULL,
        reminderDate INTEGER,
        repeatEvery TEXT,
        paid INTEGER NOT NULL DEFAULT 0,
        notifId INTEGER,
        walletId TEXT,
        note TEXT,
        expenseId TEXT
      )''',
    '''CREATE TABLE bill_payment(
        id TEXT PRIMARY KEY,
        billId TEXT NOT NULL,
        name TEXT NOT NULL,
        type TEXT,
        amount REAL NOT NULL DEFAULT 0,
        paidAt INTEGER NOT NULL,
        eventType TEXT NOT NULL DEFAULT 'payment',
        dueDate INTEGER,
        expenseId TEXT
      )''',

    // ---- Vehicle Service Log ----
    '''CREATE TABLE vehicle(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        plate TEXT,
        insuranceExpiry INTEGER,
        createdAt INTEGER NOT NULL
      )''',
    '''CREATE TABLE fuel_entry(
        id TEXT PRIMARY KEY,
        vehicleId TEXT NOT NULL,
        date INTEGER NOT NULL,
        odometer REAL,
        liters REAL,
        cost REAL
      )''',
    '''CREATE TABLE service_entry(
        id TEXT PRIMARY KEY,
        vehicleId TEXT NOT NULL,
        date INTEGER NOT NULL,
        title TEXT NOT NULL,
        odometer REAL,
        cost REAL,
        note TEXT
      )''',

    // ---- Home Inventory ----
    '''CREATE TABLE inventory_item(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        room TEXT,
        value REAL,
        warrantyExpiry INTEGER,
        photo TEXT,
        note TEXT,
        createdAt INTEGER NOT NULL
      )''',

    // ---- Pantry Inventory ----
    '''CREATE TABLE pantry_item(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        qty REAL NOT NULL DEFAULT 1,
        unit TEXT,
        expiry INTEGER,
        createdAt INTEGER NOT NULL
      )''',

    // ---- Warranty Tracker (retired; kept for upgrades & backups) ----
    '''CREATE TABLE warranty(
        id TEXT PRIMARY KEY,
        product TEXT NOT NULL,
        purchaseDate INTEGER,
        expiry INTEGER,
        invoicePhoto TEXT,
        note TEXT
      )''',

    // ---- Private Vault ----
    '''CREATE TABLE vault_item(
        id TEXT PRIMARY KEY,
        parentId TEXT,
        name TEXT NOT NULL,
        isFolder INTEGER NOT NULL DEFAULT 0,
        ref TEXT,
        mime TEXT,
        size INTEGER,
        createdAt INTEGER NOT NULL
      )''',

    // ---- Countdown (retired; kept for upgrades & backups) ----
    '''CREATE TABLE countdown_event(
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        date INTEGER NOT NULL,
        type TEXT,
        color INTEGER
      )''',

    // ---- Packing Checklist ----
    '''CREATE TABLE packing_list(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        createdAt INTEGER NOT NULL
      )''',
    '''CREATE TABLE packing_item(
        id TEXT PRIMARY KEY,
        listId TEXT NOT NULL,
        name TEXT NOT NULL,
        checked INTEGER NOT NULL DEFAULT 0
      )''',

    // ---- Study Planner ----
    '''CREATE TABLE subject(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        color INTEGER
      )''',
    '''CREATE TABLE timetable_slot(
        id TEXT PRIMARY KEY,
        subjectId TEXT NOT NULL,
        weekday INTEGER NOT NULL,
        startMinutes INTEGER NOT NULL,
        endMinutes INTEGER NOT NULL
      )''',
    '''CREATE TABLE revision(
        id TEXT PRIMARY KEY,
        subjectId TEXT NOT NULL,
        topic TEXT NOT NULL,
        done INTEGER NOT NULL DEFAULT 0,
        date INTEGER NOT NULL
      )''',

    // ---- Gift Planner ----
    '''CREATE TABLE gift(
        id TEXT PRIMARY KEY,
        person TEXT NOT NULL,
        occasion TEXT,
        budget REAL,
        idea TEXT,
        date INTEGER,
        bought INTEGER NOT NULL DEFAULT 0
      )''',

    // ---- Clipboard Manager ----
    '''CREATE TABLE clip(
        id TEXT PRIMARY KEY,
        text TEXT NOT NULL,
        favorite INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL
      )''',

    // ---- Receipt Organizer (retired; kept for upgrades & backups) ----
    '''CREATE TABLE receipt(
        id TEXT PRIMARY KEY,
        photo TEXT,
        merchant TEXT,
        amount REAL,
        date INTEGER,
        category TEXT
      )''',

    // ---- Task Reminder (added v12) ----
    '''CREATE TABLE task_reminder(
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        notes TEXT,
        remindAt INTEGER NOT NULL,
        done INTEGER NOT NULL DEFAULT 0,
        notifId INTEGER,
        createdAt INTEGER NOT NULL
      )''',

    // ---- Per-space UI preferences (added v2) ----
    '''CREATE TABLE space_pref(
        key TEXT PRIMARY KEY,
        value TEXT
      )''',

    // ---- Attendance Tracker (added v7, scheduledDays added v10) ----
    '''CREATE TABLE att_subject(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        color INTEGER,
        scheduledDays TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL
      )''',
    '''CREATE TABLE att_entry(
        id TEXT PRIMARY KEY,
        subjectId TEXT NOT NULL,
        dateKey INTEGER NOT NULL,
        status TEXT NOT NULL,
        createdAt INTEGER NOT NULL
      )''',
  ];

  /// Read a per-space preference value, or null if unset / no space open.
  Future<String?> getPref(String key) async {
    if (!isOpen) return null;
    final db = await database;
    final rows = await db.query(
      'space_pref',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  /// Write a per-space preference value (no-op if no space is open).
  Future<void> setPref(String key, String value) async {
    if (!isOpen) return;
    final db = await database;
    await db.insert('space_pref', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Delete a per-space preference (no-op if no space is open).
  Future<void> removePref(String key) async {
    if (!isOpen) return;
    final db = await database;
    await db.delete('space_pref', where: 'key = ?', whereArgs: [key]);
  }
}
