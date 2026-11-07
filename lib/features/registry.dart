import 'package:flutter/material.dart';

import 'attendance/attendance_badge.dart';
import 'attendance/attendance_screen.dart';
import 'bill/bill_screen.dart';
import 'clipboard/clipboard_screen.dart';
import 'college/college_info_screen.dart';
import 'countdown/countdown_screen.dart';
import 'discount/discount_screen.dart';
import 'emi/emi_screen.dart';
import 'expense/expense_screen.dart';
import 'fuel/fuel_screen.dart';
import 'gift/gift_screen.dart';
import 'inventory/inventory_screen.dart';
import 'notes/notes_screen.dart';
import 'packing/packing_screen.dart';
import 'pantry/pantry_screen.dart';
import 'password/password_screen.dart';
import 'pdf_tools/pdf_tools_screen.dart';
import 'pdf_tools/tools/compress_secure_screen.dart';
import 'pdf_tools/tools/convert_screen.dart';
import 'pdf_tools/tools/merge_split_screen.dart';
import 'pdf_tools/tools/organize_pages_screen.dart';
import 'pdf_tools/tools/text_editor_screen.dart';
import 'planner/planner_screen.dart';
import 'qr/qr_screen.dart';
import 'random_picker/random_picker_screen.dart';
import 'receipt/receipt_screen.dart';
import 'shopping/shopping_screen.dart';
import 'study/study_screen.dart';
import 'text_tools/text_tools_screen.dart';
import 'unit_converter/unit_converter_screen.dart';
import 'vault/vault_screen.dart';
import 'vehicle/vehicle_screen.dart';
import 'warranty/warranty_screen.dart';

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
      id: 'planner',
      title: 'Daily Planner',
      subtitle: 'Tasks, goals & calendar',
      icon: Icons.event_note_rounded,
      color: Color(0xFF1565C0),
      tier: 1,
      keywords: ['tasks', 'todo', 'calendar', 'goals', 'reminders'],
      builder: PlannerScreen.new,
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
      id: 'shopping',
      title: 'Shopping List',
      subtitle: 'Grocery lists & prices',
      icon: Icons.shopping_cart_rounded,
      color: Color(0xFF00897B),
      tier: 1,
      keywords: ['grocery', 'buy', 'cart', 'list'],
      builder: ShoppingScreen.new,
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
        'convert',
        'text',
        'document',
        'image',
      ],
      builder: PdfToolsScreen.new,
    ),
    FeatureMeta(
      id: 'pdf_text_editor',
      title: 'PDF Text Editor',
      subtitle: 'Find & replace text, layout preserved',
      icon: Icons.edit_note_rounded,
      color: Color(0xFFB71C1C),
      tier: 2,
      keywords: [
        'pdf',
        'text',
        'editor',
        'find',
        'replace',
        'edit',
        'word',
        'change',
        'modify',
      ],
      builder: TextEditorScreen.new,
    ),
    FeatureMeta(
      id: 'pdf_organize',
      title: 'Organize PDF Pages',
      subtitle: 'Reorder, rotate & delete pages',
      icon: Icons.dashboard_customize_rounded,
      color: Color(0xFFB71C1C),
      tier: 2,
      keywords: [
        'pdf',
        'organize',
        'pages',
        'reorder',
        'rotate',
        'delete',
        'page',
      ],
      builder: OrganizePagesScreen.new,
    ),
    FeatureMeta(
      id: 'pdf_merge_split',
      title: 'Merge & Split PDF',
      subtitle: 'Combine PDFs or split one apart',
      icon: Icons.merge_rounded,
      color: Color(0xFFB71C1C),
      tier: 2,
      keywords: [
        'pdf',
        'merge',
        'split',
        'combine',
        'join',
        'separate',
        'extract',
      ],
      builder: MergeSplitScreen.new,
    ),
    FeatureMeta(
      id: 'pdf_convert',
      title: 'Convert PDF',
      subtitle: 'Images → PDF and PDF → images',
      icon: Icons.swap_horiz_rounded,
      color: Color(0xFFB71C1C),
      tier: 2,
      keywords: [
        'pdf',
        'convert',
        'image',
        'jpg',
        'png',
        'pdf to image',
        'image to pdf',
      ],
      builder: ConvertScreen.new,
    ),
    FeatureMeta(
      id: 'pdf_compress_secure',
      title: 'Compress & Secure PDF',
      subtitle: 'Shrink, password-protect or unlock',
      icon: Icons.lock_rounded,
      color: Color(0xFFB71C1C),
      tier: 2,
      keywords: [
        'pdf',
        'compress',
        'secure',
        'password',
        'lock',
        'unlock',
        'encrypt',
        'decrypt',
        'shrink',
      ],
      builder: CompressSecureScreen.new,
    ),
    FeatureMeta(
      id: 'unit',
      title: 'Unit Converter',
      subtitle: 'Length, weight, temp & more',
      icon: Icons.straighten_rounded,
      color: Color(0xFF00838F),
      tier: 2,
      keywords: ['convert', 'metric', 'volume', 'speed', 'data'],
      builder: UnitConverterScreen.new,
    ),
    FeatureMeta(
      id: 'bill',
      title: 'Bill Reminder',
      subtitle: 'Never miss a due date',
      icon: Icons.receipt_long_rounded,
      color: Color(0xFFD84315),
      tier: 2,
      keywords: ['electricity', 'water', 'rent', 'insurance', 'due'],
      builder: BillScreen.new,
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
    FeatureMeta(
      id: 'vehicle',
      title: 'Vehicle Log',
      subtitle: 'Fuel, service & mileage',
      icon: Icons.directions_car_rounded,
      color: Color(0xFF283593),
      tier: 2,
      keywords: ['car', 'fuel', 'service', 'insurance', 'mileage'],
      builder: VehicleScreen.new,
    ),
    FeatureMeta(
      id: 'inventory',
      title: 'Home Inventory',
      subtitle: 'Items, photos & warranty',
      icon: Icons.inventory_2_rounded,
      color: Color(0xFF4E342E),
      tier: 2,
      keywords: ['belongings', 'value', 'insurance', 'photos'],
      builder: InventoryScreen.new,
    ),

    // ---------------- Tier 3 ----------------
    FeatureMeta(
      id: 'pantry',
      title: 'Pantry Inventory',
      subtitle: 'Track food & expiry',
      icon: Icons.kitchen_rounded,
      color: Color(0xFF558B2F),
      tier: 3,
      keywords: ['food', 'expiry', 'kitchen', 'stock'],
      builder: PantryScreen.new,
    ),
    FeatureMeta(
      id: 'warranty',
      title: 'Warranty Tracker',
      subtitle: 'Purchase & expiry dates',
      icon: Icons.verified_user_rounded,
      color: Color(0xFF00695C),
      tier: 3,
      keywords: ['guarantee', 'invoice', 'expiry', 'product'],
      builder: WarrantyScreen.new,
    ),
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
    FeatureMeta(
      id: 'emi',
      title: 'EMI Calculator',
      subtitle: 'Loan EMI & schedule',
      icon: Icons.calculate_rounded,
      color: Color(0xFF5D4037),
      tier: 3,
      keywords: ['loan', 'interest', 'installment', 'compare'],
      builder: EmiScreen.new,
    ),
    FeatureMeta(
      id: 'discount',
      title: 'Discount Calculator',
      subtitle: 'Discounts, GST & final price',
      icon: Icons.local_offer_rounded,
      color: Color(0xFFAD1457),
      tier: 3,
      keywords: ['sale', 'offer', 'tax', 'gst', 'price'],
      builder: DiscountScreen.new,
    ),

    // ---------------- Tier 4 ----------------
    FeatureMeta(
      id: 'fuel',
      title: 'Fuel Cost Calculator',
      subtitle: 'Trip fuel cost estimate',
      icon: Icons.local_gas_station_rounded,
      color: Color(0xFFEF6C00),
      tier: 4,
      keywords: ['trip', 'distance', 'mileage', 'petrol', 'diesel'],
      builder: FuelScreen.new,
    ),
    FeatureMeta(
      id: 'countdown',
      title: 'Countdown',
      subtitle: 'Track important events',
      icon: Icons.hourglass_bottom_rounded,
      color: Color(0xFFC62828),
      tier: 4,
      keywords: ['event', 'birthday', 'exam', 'trip', 'timer'],
      builder: CountdownScreen.new,
    ),
    FeatureMeta(
      id: 'packing',
      title: 'Packing Checklist',
      subtitle: 'Travel packing lists',
      icon: Icons.luggage_rounded,
      color: Color(0xFF00796B),
      tier: 4,
      keywords: ['travel', 'trip', 'template', 'checklist'],
      builder: PackingScreen.new,
    ),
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
    FeatureMeta(
      id: 'gift',
      title: 'Gift Planner',
      subtitle: 'Ideas, budget & reminders',
      icon: Icons.card_giftcard_rounded,
      color: Color(0xFFC2185B),
      tier: 4,
      keywords: ['present', 'birthday', 'budget', 'idea'],
      builder: GiftScreen.new,
    ),

    // ---------------- Tier 5 ----------------
    FeatureMeta(
      id: 'clipboard',
      title: 'Clipboard Manager',
      subtitle: 'Saved clips & favorites',
      icon: Icons.content_paste_rounded,
      color: Color(0xFF512DA8),
      tier: 5,
      keywords: ['copy', 'paste', 'text', 'history'],
      builder: ClipboardScreen.new,
    ),
    FeatureMeta(
      id: 'receipt',
      title: 'Receipt Organizer',
      subtitle: 'Scan & categorize receipts',
      icon: Icons.receipt_rounded,
      color: Color(0xFF00838F),
      tier: 5,
      keywords: ['expense', 'photo', 'shop', 'category'],
      builder: ReceiptScreen.new,
    ),
    FeatureMeta(
      id: 'text_tools',
      title: 'Text Tools',
      subtitle: 'Count, case, trim, dedupe',
      icon: Icons.text_fields_rounded,
      color: Color(0xFF546E7A),
      tier: 5,
      keywords: ['character', 'word', 'uppercase', 'lowercase', 'space'],
      builder: TextToolsScreen.new,
    ),
    FeatureMeta(
      id: 'random_picker',
      title: 'Random Picker',
      subtitle: 'Names, dice, coin & wheel',
      icon: Icons.casino_rounded,
      color: Color(0xFFF57F17),
      tier: 5,
      keywords: ['random', 'dice', 'coin', 'wheel', 'pick'],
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
