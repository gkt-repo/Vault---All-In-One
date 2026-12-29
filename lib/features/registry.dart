import 'package:flutter/material.dart';

import 'attendance/attendance_badge.dart';
import 'attendance/attendance_screen.dart';
import 'bill/bill_screen.dart';
import 'college/college_info_screen.dart';
import 'notes/notes_screen.dart';
import 'pdf_tools/pdf_tools_screen.dart';
import 'qr/qr_screen.dart';
import 'random_picker/random_picker_screen.dart';
import 'study/study_screen.dart';
import 'task_reminder/task_reminder_screen.dart';
import 'text_tools/text_tools_screen.dart';
import 'vault/vault_screen.dart';

/// Logical groups used to organize tools on the home screen and pin sheet.
enum FeatureCategory {
  campus(
    label: 'Campus',
    color: Color(0xFF0B7A66),
    darkAccent: Color(0xFF42C9AF),
  ),
  personal(
    label: 'Personal',
    color: Color(0xFFBF5416),
    darkAccent: Color(0xFFF3975C),
  ),
  files(
    label: 'Files & Vault',
    color: Color(0xFFB42D43),
    darkAccent: Color(0xFFEE7B8E),
  ),
  utilities(
    label: 'Utilities',
    color: Color(0xFF394BBF),
    darkAccent: Color(0xFF8C9EFF),
  );

  final String label;

  /// Rich, WCAG-AA-verified solid fill for rounded-square icon badges.
  final Color color;

  /// Brighter tint for category dots, labels, and text on dark surfaces.
  final Color darkAccent;

  const FeatureCategory({
    required this.label,
    required this.color,
    required this.darkAccent,
  });

  Color accentFor(bool isDark) => isDark ? darkAccent : color;
}

/// Metadata describing one feature/tile in the app. The home screen, search,
/// and reorder logic all operate purely off this list — nothing else hard-codes
/// the set of features. Add a feature by appending one entry here.
class FeatureMeta {
  final String id; // stable id, used for saved order — never change it
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final FeatureCategory category;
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
    required this.category,
    required this.tier,
    required this.builder,
    this.keywords = const [],
    this.badge,
  });

  Color accentFor(bool isDark) =>
      isDark ? Color.lerp(color, Colors.white, 0.38)! : color;

  bool matches(String query) {
    if (query.isEmpty) return true;
    final q = query.toLowerCase();
    return title.toLowerCase().contains(q) ||
        subtitle.toLowerCase().contains(q) ||
        category.label.toLowerCase().contains(q) ||
        keywords.any((k) => k.toLowerCase().contains(q));
  }
}

class FeatureRegistry {
  FeatureRegistry._();

  /// The single source of truth for all features, in default (tier) order.
  static const List<FeatureMeta> all = [
    // ---------------- Campus ----------------
    FeatureMeta(
      id: 'college_info',
      title: 'College Info',
      subtitle: 'Official NIT information & results',
      icon: Icons.account_balance_outlined,
      color: Color(0xFF0B7A66),
      category: FeatureCategory.campus,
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
      id: 'attendance',
      title: 'Attendance Tracker',
      subtitle: 'Mark classes & track %',
      icon: Icons.fact_check_outlined,
      color: Color(0xFF0B7A66),
      category: FeatureCategory.campus,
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
      icon: Icons.menu_book_outlined,
      color: Color(0xFF0B7A66),
      category: FeatureCategory.campus,
      tier: 4,
      keywords: ['exam', 'timetable', 'subjects', 'revision'],
      builder: StudyScreen.new,
    ),

    // ---------------- Personal ----------------
    FeatureMeta(
      id: 'notes',
      title: 'Notes',
      subtitle: 'Notes, checklists & folders',
      icon: Icons.sticky_note_2_outlined,
      color: Color(0xFFBF5416),
      category: FeatureCategory.personal,
      tier: 1,
      keywords: ['memo', 'checklist', 'lock', 'folders', 'write'],
      builder: NotesScreen.new,
    ),
    FeatureMeta(
      id: 'task_reminder',
      title: 'Task Reminder',
      subtitle: 'Schedule tasks with date & time alerts',
      icon: Icons.alarm_outlined,
      color: Color(0xFFBF5416),
      category: FeatureCategory.personal,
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
      id: 'borrow_lend',
      title: 'Borrow / Lend',
      subtitle: 'Receivables & repayments',
      icon: Icons.swap_horiz_outlined,
      color: Color(0xFFBF5416),
      category: FeatureCategory.personal,
      tier: 2,
      keywords: [
        'borrow',
        'lend',
        'loan',
        'receivable',
        'repayment',
        'udhar',
      ],
      builder: BorrowLendScreen.new,
    ),

    // ---------------- Files & Vault ----------------
    FeatureMeta(
      id: 'pdf_tools',
      title: 'PDF Tools',
      subtitle: 'Edit, organize, merge & convert',
      icon: Icons.picture_as_pdf_outlined,
      color: Color(0xFFB42D43),
      category: FeatureCategory.files,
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
      id: 'vault',
      title: 'Private Vault',
      subtitle: 'Any file or folder, PIN locked',
      icon: Icons.lock_outlined,
      color: Color(0xFFB42D43),
      category: FeatureCategory.files,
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

    // ---------------- Utilities ----------------
    FeatureMeta(
      id: 'qr',
      title: 'QR Tools',
      subtitle: 'Scan & generate QR codes',
      icon: Icons.qr_code_2_outlined,
      color: Color(0xFF394BBF),
      category: FeatureCategory.utilities,
      tier: 2,
      keywords: ['scan', 'barcode', 'wifi', 'contact', 'generate'],
      builder: QrScreen.new,
    ),
    FeatureMeta(
      id: 'text_tools',
      title: 'Text & Clipboard',
      subtitle: 'Transform text & saved clips',
      icon: Icons.text_fields_outlined,
      color: Color(0xFF394BBF),
      category: FeatureCategory.utilities,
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
      icon: Icons.casino_outlined,
      color: Color(0xFF394BBF),
      category: FeatureCategory.utilities,
      tier: 5,
      keywords: ['random', 'dice', 'coin', 'number', 'pick'],
      builder: RandomPickerScreen.new,
    ),
  ];

  static final Map<String, FeatureMeta> byId = {for (final f in all) f.id: f};

  /// Groups [features] in display order by [FeatureCategory], preserving the
  /// relative order of items within each category and omitting empty groups.
  static List<({FeatureCategory category, List<FeatureMeta> items})>
  groupByCategory(List<FeatureMeta> features) {
    return [
      for (final cat in FeatureCategory.values)
        if (features.any((f) => f.category == cat))
          (
            category: cat,
            items: features.where((f) => f.category == cat).toList(),
          ),
    ];
  }

  /// Default tile order: alphabetical by title. A user's saved reorder (if any)
  /// overrides this; new spaces and a reset fall back to A→Z.
  static List<String> get defaultOrder {
    final sorted = [...all]
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return [for (final f in sorted) f.id];
  }
}
