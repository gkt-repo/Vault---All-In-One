import 'package:campus_vault/core/db/dao.dart';
import 'package:campus_vault/features/text_tools/text_tools_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryClipDao extends Dao<Clip> {
  final Map<String, Clip> items = {};

  _InMemoryClipDao()
    : super('clip', toMap: (c) => c.toMap(), fromMap: Clip.fromMap);

  @override
  Future<List<Clip>> all({
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
  }) async {
    final list = items.values.map((c) => Clip.fromMap(c.toMap())).toList();
    list.sort((a, b) {
      if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
      return b.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  @override
  Future<void> upsert(Clip value) async {
    items[value.id] = Clip.fromMap(value.toMap());
  }

  @override
  Future<void> delete(String id) async {
    items.remove(id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('transforms text, saves clip, and sends clip back to editor', (
    tester,
  ) async {
    final dao = _InMemoryClipDao();
    await dao.upsert(
      Clip(id: 'c1', text: 'saved snippet', createdAt: 1700000000000),
    );

    String clipboardText = 'pasted from clipboard';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': clipboardText};
          }
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            clipboardText = args['text'] as String;
            return null;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.pumpWidget(MaterialApp(home: TextToolsScreen(dao: dao)));
    await tester.pumpAndSettle();

    expect(find.text('Text & Clipboard'), findsOneWidget);
    expect(find.text('Text Tools'), findsOneWidget);
    expect(find.text('Clipboard'), findsOneWidget);

    final listScrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;

    // Transform text and verify Undo.
    await tester.enterText(find.byType(TextField).first, 'hello world');
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('UPPERCASE'),
      150,
      scrollable: listScrollable,
    );
    await tester.tap(find.text('UPPERCASE'));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('HELLO WORLD'),
      -150,
      scrollable: listScrollable,
    );
    expect(find.text('HELLO WORLD'), findsOneWidget);

    // Save transformed text into Clipboard tab.
    await tester.scrollUntilVisible(
      find.text('Save clip'),
      150,
      scrollable: listScrollable,
    );
    await tester.tap(find.text('Save clip'));
    await tester.pumpAndSettle();
    expect(dao.items.values.any((c) => c.text == 'HELLO WORLD'), isTrue);

    await tester.scrollUntilVisible(
      find.text('Undo'),
      -150,
      scrollable: listScrollable,
    );
    await tester.tap(find.text('Undo'));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('hello world'),
      -150,
      scrollable: listScrollable,
    );
    expect(find.text('hello world'), findsOneWidget);

    // Switch to Clipboard tab, verify saved clips & send one back to Text Tools.
    await tester.tap(find.text('Clipboard'));
    await tester.pumpAndSettle();

    expect(find.text('HELLO WORLD'), findsOneWidget);
    expect(find.text('saved snippet'), findsOneWidget);
    expect(find.text('Save clipboard'), findsOneWidget);

    // Save from system clipboard.
    await tester.tap(find.text('Save clipboard'));
    await tester.pumpAndSettle();
    expect(find.text('pasted from clipboard'), findsOneWidget);

    // Send "saved snippet" back to Text Tools.
    final snippetTile = find.ancestor(
      of: find.text('saved snippet'),
      matching: find.byType(ListTile),
    );
    await tester.tap(
      find.descendant(
        of: snippetTile,
        matching: find.byIcon(Icons.edit_note_rounded),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('saved snippet'), findsOneWidget);
    expect(find.text('UPPERCASE'), findsOneWidget);
  });
}
