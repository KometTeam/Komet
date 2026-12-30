import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/core/storage/quick_reply_store.dart';
import 'package:komet/frontend/widgets/quick_replies_dialog.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _SyntheticPathProvider(this.directory);
  final String directory;
  @override
  Future<String?> getApplicationSupportPath() async => directory;
}

const _owner = 710001;
const _other = 710002;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final directory = Directory.systemTemp.createTempSync(
      'synthetic_quick_replies',
    );
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    addTearDown(() async {
      await AppDatabase.close();
      directory.deleteSync(recursive: true);
    });
    await AppDatabase.init();
    await AppDatabase.saveProfile(ProfileData.stub(_owner));
    await AppDatabase.saveProfile(ProfileData.stub(_other));
  });

  test('validates UTF-8 limits and preserves the complete draft', () {
    expect(QuickReply.validated('  Hello  ', ' line \n'), isNotNull);
    expect(QuickReply.validated('a\nb', 'body'), isNull);
    expect(QuickReply.validated('я' * 61, 'body'), isNull);
    expect(QuickReply.validated('title', 'я' * 1025), isNull);
    expect(QuickReply.validated('title', '   '), isNull);
    expect(QuickReply.appendToDraft('', 'new'), 'new');
    expect(QuickReply.appendToDraft('old ', 'new'), 'old \nnew');
    expect(QuickReply.appendToDraft('old\n', 'new'), 'old\nnew');
  });

  test(
    'CRUD persists per-account and no stale edits overwrite current data',
    () async {
      final store = QuickReplyStore(_owner, () => true);
      final other = QuickReplyStore(_other, () => true);
      final initial = await store.load();
      final first = await store.save(initial, [const QuickReply('A', 'one')]);
      expect((await other.load()).items, isEmpty);
      expect(await store.select(first, 0), 'one');
      final edited = await store.save(first, [const QuickReply('B', 'two')]);
      await expectLater(store.save(first, []), throwsStateError);
      await expectLater(store.select(first, 0), throwsStateError);
      expect(await store.select(edited, 0), 'two');
      await store.save(edited, []);
      expect((await store.load()).items, isEmpty);
    },
  );

  test('two concurrent editors cannot overwrite one another', () async {
    final store = QuickReplyStore(_owner, () => true);
    final initial = await store.load();
    Future<bool> save(String text) async {
      try {
        await store.save(initial, [QuickReply(text, text)]);
        return true;
      } catch (_) {
        return false;
      }
    }

    final saved = await Future.wait([save('A'), save('B')]);
    expect(saved.where((x) => x), hasLength(1));
    expect((await store.load()).items, hasLength(1));
  });

  test('invalid scope, limits and corrupted data fail closed', () async {
    var active = true;
    final store = QuickReplyStore(_owner, () => active);
    final initial = await store.load();
    await expectLater(
      store.save(initial, List.generate(25, (_) => const QuickReply('a', 'b'))),
      throwsFormatException,
    );
    active = false;
    await expectLater(store.save(initial, []), throwsStateError);
    active = true;
    await AppDatabase.setSyncValue(
      _owner,
      QuickReplyStore.key,
      'corrupt synthetic',
    );
    await expectLater(store.load(), throwsFormatException);
    await expectLater(store.save(initial, []), throwsStateError);
    expect(
      await AppDatabase.getSyncValue(_owner, QuickReplyStore.key),
      'corrupt synthetic',
    );
  });

  test('deleting local account removes its saved templates', () async {
    final store = QuickReplyStore(_owner, () => true);
    await store.save(await store.load(), [const QuickReply('A', 'one')]);
    await AppDatabase.deleteAccount(_owner);
    expect(await AppDatabase.getSyncValue(_owner, QuickReplyStore.key), isNull);
  });

  testWidgets(
    'add, edit, select, and delete a real template through the dialog',
    (tester) async {
      final store = QuickReplyStore(_owner, () => true);
      String draft = 'Existing draft';
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  final reply = await showQuickRepliesDialog(context, store);
                  if (reply != null) {
                    draft = QuickReply.appendToDraft(draft, reply);
                  }
                },
                child: const Text('Open templates'),
              ),
            ),
          ),
        ),
      );
      Future<void> waitFor(Finder finder) async {
        for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(finder, findsOneWidget);
      }

      await tester.tap(find.text('Open templates'));
      await tester.pump();
      await waitFor(find.text('No templates yet'));
      await tester.tap(find.text('Add template'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), 'Meeting');
      await tester.enterText(find.byType(TextField).at(1), 'Synthetic reply');
      await tester.tap(find.text('Save template'));
      await tester.pump();
      await waitFor(find.byTooltip('Edit template'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit template'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), 'Changed reply');
      await tester.tap(find.text('Save template'));
      await tester.pump();
      await waitFor(
        find.descendant(
          of: find.byType(ListTile),
          matching: find.text('Changed reply'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Meeting'));
      await tester.pump();
      for (var i = 0; i < 40 && draft == 'Existing draft'; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(draft, 'Existing draft\nChanged reply');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open templates'));
      await tester.pump();
      await waitFor(find.byTooltip('Edit template'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete template'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete template'));
      await tester.pump();
      await waitFor(find.text('No templates yet'));
      expect(draft, 'Existing draft\nChanged reply');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
