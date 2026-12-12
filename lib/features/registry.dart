import 'package:flutter/material.dart';

import 'attendance/attendance_badge.dart';
import 'attendance/attendance_screen.dart';
import 'bill/bill_screen.dart';
import 'college/college_info_screen.dart';
import 'expense/expense_screen.dart';
import 'notes/notes_screen.dart';
import 'password/password_screen.dart';
import 'pdf_tools/pdf_tools_screen.dart';
import 'qr/qr_screen.dart';
import 'random_picker/random_picker_screen.dart';
import 'study/study_screen.dart';
import 'task_reminder/task_reminder_screen.dart';
import 'text_tools/text_tools_screen.dart';
import 'vault/vault_screen.dart';

/// Metadata describing one feature/tile in the app. The home screen, search,
/// and reorder logic all operate purely off this list — nothing else hard-codes
/// the set of features. Add a feature by appending one entry here.
class FeatureMeta {
  final String id; // stable id, used for saved order — never change it
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final int tier;
  final List<String> keywords;
  final Widget Function() builder;

  /// Optional live widget rendered inside the tile next to the title (e.g.
  /// the Attendance Tracker's overall percentage pill). Most tiles have none.
  final Widget Function()? badge;

  const FeatureMeta({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.tier,
    required this.builder,
    this.keywords = const [],
    this.badge,
  });

  bool matches(String query) {
    if (query.isEmpty) return true;
    final q = query.toLowerCase();
    return title.toLowerCase().contains(q) ||
        subtitle.toLowerCase().contains(q) ||
        keywords.any((k) => k.toLowerCase().contains(q));
  }
}

class FeatureRegistry {
  FeatureRegistry._();

  /// The single source of truth for all features, in default (tier) order.
  static const List<FeatureMeta> all = [
    // ---------------- Tier 1 ----------------
    FeatureMeta(
      id: 'college_info',
      title: 'College Info',
      subtitle: 'Official NIT information & results',
      icon: Icons.school_rounded,
      color: Color(0xFF00695C),
      tier: 1,
      keywords: [
        'college',
        'nit',
        'hamirpur',
        'result',
        'notice',
        'fees',
        'hostel',
        'academic',
      ],
      builder: CollegeInfoScreen.new,
    ),
    FeatureMeta(
      id: 'expense',
      title: 'Expense Tracker',
      subtitle: 'Income, expenses & budgets',
      icon: Icons.account_balance_wallet_rounded,
      color: Color(0xFF2E7D32),
      tier: 1,
      keywords: ['money', 'budget', 'spending', 'income', 'finance'],
      builder: ExpenseScreen.new,
    ),
    FeatureMeta(
      id: 'notes',
      title: 'Notes',
      subtitle: 'Notes, checklists & folders',
      icon: Icons.sticky_note_2_rounded,
      color: Color(0xFFF9A825),
      tier: 1,
      keywords: ['memo', 'checklist', 'lock', 'folders', 'write'],
      builder: NotesScreen.new,
    ),
    FeatureMeta(
      id: 'task_reminder',
      title: 'Task Reminder',
      subtitle: 'Schedule tasks with date & time alerts',
      icon: Icons.alarm_add_rounded,
      color: Color(0xFF1565C0),
      tier: 1,
      keywords: [
        'task',
        'reminder',
        'todo',
        'schedule',
        'notification',
        'alarm',
        'date',
        'time',
      ],
      builder: TaskReminderScreen.new,
    ),
    FeatureMeta(
      id: 'password',
      title: 'Password Generator',
      subtitle: 'Secure & pronounceable',
      icon: Icons.password_rounded,
      color: Color(0xFF6A1B9A),
      tier: 1,
      keywords: ['secure', 'random', 'strength', 'generate'],
      builder: PasswordScreen.new,
    ),

    // ---------------- Tier 2 ----------------
    FeatureMeta(
      id: 'qr',
      title: 'QR Tools',
      subtitle: 'Scan & generate QR codes',
      icon: Icons.qr_code_2_rounded,
      color: Color(0xFF37474F),
      tier: 2,
      keywords: ['scan', 'barcode', 'wifi', 'contact', 'generate'],
      builder: QrScreen.new,
    ),
    FeatureMeta(
      id: 'pdf_tools',
      title: 'PDF Tools',
      subtitle: 'Edit, organize, merge & convert',
      icon: Icons.picture_as_pdf_rounded,
      color: Color(0xFFB71C1C),
      tier: 2,
      keywords: [
        'pdf',
        'merge',
        'split',
        'compress',
        'organize',
        'rotate',
        'password',
        'protect',
        'unlock',
        'encrypt',
        'decrypt',
        'convert',
        'edit',
        'replace',
        'text',
        'document',
        'image',
      ],
      builder: PdfToolsScreen.new,
    ),
    FeatureMeta(
      id: 'borrow_lend',
      title: 'Borrow / Lend',
      subtitle: 'Receivables, rent & repayments',
      icon: Icons.swap_horiz_rounded,
      color: Color(0xFF1976D2),
      tier: 2,
      keywords: [
        'borrow',
        'lend',
        'loan',
        'receivable',
        'renter',
        'tenant',
        'repayment',
        'udhar',
      ],
      builder: BorrowLendScreen.new,
    ),
    FeatureMeta(
      id: 'home_renters',
      title: 'Home Renters',
      subtitle: 'Monthly rent receivables',
      icon: Icons.home_work_rounded,
      color: Color(0xFF7B1FA2),
      tier: 2,
      keywords: [
        'home',
        'rent',
        'renter',
        'tenant',
        'monthly',
        'receivable',
        'received',
      ],
      builder: RentersScreen.new,
    ),

    // ---------------- Tier 3 ----------------
    FeatureMeta(
      id: 'vault',
      title: 'Private Vault',
      subtitle: 'Any file or folder, PIN locked',
      icon: Icons.security_rounded,
      color: Color(0xFF455A64),
      tier: 3,
      keywords: [
        'files',
        'folder',
        'vault',
        'secure',
        'private',
        'pdf',
        'video',
        'photo',
      ],
      builder: VaultScreen.new,
    ),

    // ---------------- Tier 4 ----------------
    FeatureMeta(
      id: 'attendance',
      title: 'Attendance Tracker',
      subtitle: 'Mark classes & track %',
      icon: Icons.fact_check_rounded,
      color: Color(0xFF0288D1),
      tier: 4,
      keywords: [
        'attendance',
        'present',
        'absent',
        'cancelled',
        'extra',
        'class',
        'lecture',
        'subject',
        'percentage',
        'college',
      ],
      builder: AttendanceScreen.new,
      badge: AttendanceTileBadge.new,
    ),
    FeatureMeta(
      id: 'study',
      title: 'Study Planner',
      subtitle: 'Subjects & revision',
      icon: Icons.school_rounded,
      color: Color(0xFF303F9F),
      tier: 4,
      keywords: ['exam', 'timetable', 'subjects', 'revision'],
      builder: StudyScreen.new,
    ),

    // ---------------- Tier 5 ----------------
    FeatureMeta(
      id: 'text_tools',
      title: 'Text & Clipboard',
      subtitle: 'Transform text & saved clips',
      icon: Icons.text_fields_rounded,
      color: Color(0xFF546E7A),
      tier: 5,
      keywords: [
        'text',
        'character',
        'word',
        'uppercase',
        'lowercase',
        'space',
        'clipboard',
        'copy',
        'paste',
        'clips',
        'history',
      ],
      builder: TextToolsScreen.new,
    ),
    FeatureMeta(
      id: 'random_picker',
      title: 'Random Picker',
      subtitle: 'Names, dice, coin & number',
      icon: Icons.casino_rounded,
      color: Color(0xFFF57F17),
      tier: 5,
      keywords: ['random', 'dice', 'coin', 'number', 'pick'],
      builder: RandomPickerScreen.new,
    ),
  ];

  static final Map<String, FeatureMeta> byId = {for (final f in all) f.id: f};

  /// Default tile order: alphabetical by title. A user's saved reorder (if any)
  /// overrides this; new spaces and a reset fall back to A→Z.
  static List<String> get defaultOrder {
    final sorted = [...all]
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return [for (final f in sorted) f.id];
  }
}
