import 'dart:async';
import 'dart:convert';

import 'package:app_changelog/whats_new.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _seenKey = 'app_changelog.seen_version';
const _launchedKey = 'app_changelog.launched_version';

const _changelog = '''
## 2.6.0
- Not released yet

## 2.5.0
- Total before you pay
- @ios: On iPad
- Bug fixes

## @android: 2.4.9
- Android only

## 2.4.2
- Dark mode
- Bug fixes

## 2.4.1
- Old
''';

/// Records what runs, and shows the notes as plain text.
class _TestWhatsNew extends WhatsNew {
  _TestWhatsNew({this.ready = true, this.existing, this.failing = false});

  bool ready;
  bool? existing;
  bool failing;
  final log = <String>[];

  @override
  void appInstalled(AppVersion version) {
    log.add('installed $version');
    if (failing) throw StateError('hook');
  }

  @override
  void appUpdated(AppVersion? from, AppVersion to) {
    log.add('updated $from > $to');
    if (failing) throw StateError('hook');
  }

  @override
  bool canShow(BuildContext context) => ready;

  @override
  Future<bool> isExistingInstall() async =>
      existing ?? await super.isExistingInstall();

  @override
  Widget whatsNew(BuildContext context, List<PlatformRelease> releases) =>
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(
          '${releases.map((r) => r.version).join(', ')}: '
          '${releases.notes.join(', ')}',
        ),
      );
}

class _CustomStorage extends _TestWhatsNew {
  final Map<String, String> values = {_seenKey: '2.4.2'};

  @override
  Future<AppChangelog> loadChangelog() async =>
      AppChangelog.parse('## 2.5.0\n- From the server');

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _Sheet extends _TestWhatsNew {
  @override
  Future<void> present(BuildContext context, Widget child) =>
      showModalBottomSheet<void>(context: context, builder: (_) => child);
}

class _BrokenPresent extends _TestWhatsNew {
  bool broken = true;

  @override
  Future<void> present(BuildContext context, Widget child) =>
      broken ? throw StateError('present') : super.present(context, child);
}

class _FailsOnClose extends _TestWhatsNew {
  @override
  Future<void> present(BuildContext context, Widget child) async {
    await super.present(context, child);
    throw StateError('closed');
  }
}

final Finder _notes = find.byType(TextButton);

void main() {
  late String changelog;

  setUp(() {
    changelog = _changelog;
    SharedPreferences.setMockInitialValues({});
    WhatsNew.reset();
  });

  void install(String version, {DateTime? installed, DateTime? updated}) =>
      PackageInfo.setMockInitialValues(
        appName: 'app',
        packageName: 'app',
        version: version,
        buildNumber: '1',
        buildSignature: '',
        installTime: installed,
        updateTime: updated,
      );

  /// Opens the app at [version], as a new launch.
  Future<void> launch(
    WidgetTester tester,
    WhatsNew whatsNew,
    String version, {
    bool preview = false,
    DateTime? installed,
    DateTime? updated,
  }) async {
    WhatsNew.reset();
    rootBundle.clear();
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/assets',
      (_) async => ByteData.sublistView(utf8.encode(changelog)),
    );
    install(version, installed: installed, updated: updated);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        home: WhatsNewScope(
          whatsNew,
          preview: preview,
          child: const Text('home'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
  }

  Future<String?> stored(String key) async =>
      (await SharedPreferences.getInstance()).getString(key);

  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  group('hooks and notes', () {
    testWidgets('a new install runs its hook once and shows no notes',
        (tester) async {
      final whatsNew = _TestWhatsNew();
      await launch(tester, whatsNew, '2.5.0');
      await launch(tester, whatsNew, '2.5.0');

      expect(whatsNew.log, ['installed 2.5.0']);
      expect(_notes, findsNothing);
    }, variant: ios);

    testWidgets('an update shows every missed release once, without repeats',
        (tester) async {
      SharedPreferences.setMockInitialValues({_seenKey: '2.4.1'});
      final whatsNew = _TestWhatsNew();
      await launch(tester, whatsNew, '2.5.0');

      expect(
        find.text(
          '2.5.0, 2.4.2: Total before you pay, On iPad, Bug fixes, Dark mode',
        ),
        findsOneWidget,
      );

      await tester.tap(_notes);
      await tester.pumpAndSettle();
      expect(_notes, findsNothing);

      await launch(tester, whatsNew, '2.5.0');
      expect(_notes, findsNothing);
      expect(whatsNew.log, ['updated 2.4.1 > 2.5.0']);
    }, variant: ios);

    testWidgets('a later update starts from the version that last ran',
        (tester) async {
      final whatsNew = _TestWhatsNew();
      await launch(tester, whatsNew, '2.4.1');
      await launch(tester, whatsNew, '2.4.2');
      await launch(tester, whatsNew, '2.5.0');

      expect(whatsNew.log, [
        'installed 2.4.1',
        'updated 2.4.1 > 2.4.2',
        'updated 2.4.2 > 2.5.0',
      ]);
    }, variant: ios);

    testWidgets('waiting to show the notes does not repeat the update hook',
        (tester) async {
      SharedPreferences.setMockInitialValues({_seenKey: '2.4.2'});
      final whatsNew = _TestWhatsNew(ready: false);
      await launch(tester, whatsNew, '2.5.0');
      await launch(tester, whatsNew, '2.5.0');
      expect(_notes, findsNothing);

      whatsNew.ready = true;
      await launch(tester, whatsNew, '2.5.0');
      expect(_notes, findsOneWidget);
      expect(whatsNew.log, ['updated 2.4.2 > 2.5.0']);
    }, variant: ios);

    testWidgets('going back a version does nothing', (tester) async {
      SharedPreferences.setMockInitialValues({_seenKey: '2.5.0'});
      final whatsNew = _TestWhatsNew();
      await launch(tester, whatsNew, '2.4.2');

      expect(whatsNew.log, isEmpty);
      expect(_notes, findsNothing);
      expect(await stored(_seenKey), '2.5.0');
    }, variant: ios);
  });

  group('apps published before they tracked versions', () {
    testWidgets('someone who had the app sees only the installed version',
        (tester) async {
      final whatsNew = _TestWhatsNew(existing: true);
      await launch(tester, whatsNew, '2.5.0');

      expect(
        find.text('2.5.0: Total before you pay, Bug fixes'),
        findsOneWidget,
      );
      expect(whatsNew.log, ['updated null > 2.5.0']);
    }, variant: android);

    testWidgets('Android works out an update from its install dates',
        (tester) async {
      final whatsNew = _TestWhatsNew();
      await launch(
        tester,
        whatsNew,
        '2.5.0',
        installed: DateTime(2026),
        updated: DateTime(2026, 2),
      );

      expect(whatsNew.log, ['updated null > 2.5.0']);
    }, variant: android);

    testWidgets('Android works out a new install from its install dates',
        (tester) async {
      final whatsNew = _TestWhatsNew();
      await launch(
        tester,
        whatsNew,
        '2.5.0',
        installed: DateTime(2026),
        updated: DateTime(2026),
      );

      expect(whatsNew.log, ['installed 2.5.0']);
    }, variant: android);

    testWidgets('iOS file dates are not trusted', (tester) async {
      final whatsNew = _TestWhatsNew();
      await launch(
        tester,
        whatsNew,
        '2.5.0',
        installed: DateTime(2026),
        updated: DateTime(2026, 2),
      );

      expect(whatsNew.log, ['installed 2.5.0']);
      expect(_notes, findsNothing);
    }, variant: ios);

    testWidgets('an app that already called track() keeps its place',
        (tester) async {
      SharedPreferences.setMockInitialValues({_seenKey: '2.4.2'});
      await launch(tester, _TestWhatsNew(), '2.4.2');
      final whatsNew = _TestWhatsNew();
      await launch(tester, whatsNew, '2.5.0');

      expect(whatsNew.log, ['updated 2.4.2 > 2.5.0']);
    }, variant: ios);
  });

  group('errors never stop the app', () {
    testWidgets('a malformed changelog is reported', (tester) async {
      SharedPreferences.setMockInitialValues({_seenKey: '2.4.2'});
      changelog = '## nonsense\n- x';
      await launch(tester, _TestWhatsNew(), '2.5.0');

      expect(tester.takeException(), isA<ChangelogFormatException>());
      expect(await stored(_seenKey), '2.4.2');
    }, variant: ios);

    testWidgets('an installed version that cannot be read is reported',
        (tester) async {
      final whatsNew = _TestWhatsNew();
      await launch(tester, whatsNew, '2.5');

      expect(tester.takeException(), isFormatException);
      expect(whatsNew.log, isEmpty);
    }, variant: ios);

    testWidgets('a failed update hook runs again, and the notes still show',
        (tester) async {
      SharedPreferences.setMockInitialValues({_seenKey: '2.4.2'});
      final whatsNew = _TestWhatsNew(failing: true);
      await launch(tester, whatsNew, '2.5.0');
      expect(tester.takeException(), isStateError);
      expect(_notes, findsOneWidget);

      whatsNew.failing = false;
      await launch(tester, whatsNew, '2.5.0');
      await launch(tester, whatsNew, '2.5.0');
      expect(
        whatsNew.log,
        ['updated 2.4.2 > 2.5.0', 'updated 2.4.2 > 2.5.0'],
      );
    }, variant: ios);

    testWidgets('a failed install hook runs again as an install',
        (tester) async {
      final whatsNew = _TestWhatsNew(failing: true);
      await launch(tester, whatsNew, '2.5.0');
      expect(tester.takeException(), isStateError);

      whatsNew.failing = false;
      await launch(tester, whatsNew, '2.5.0');
      await launch(tester, whatsNew, '2.5.0');
      expect(whatsNew.log, ['installed 2.5.0', 'installed 2.5.0']);
    }, variant: ios);

    testWidgets('a failed hook keeps an unknown earlier version unknown',
        (tester) async {
      final whatsNew = _TestWhatsNew(existing: true, failing: true);
      await launch(tester, whatsNew, '2.5.0');
      expect(tester.takeException(), isStateError);
      expect(await stored(_launchedKey), 'unknown');

      whatsNew.failing = false;
      await launch(tester, whatsNew, '2.5.0');
      expect(whatsNew.log.last, 'updated null > 2.5.0');
      expect(await stored(_launchedKey), '2.5.0');
    }, variant: ios);

    testWidgets('an error after the notes open is reported', (tester) async {
      SharedPreferences.setMockInitialValues({_seenKey: '2.4.2'});
      await launch(tester, _FailsOnClose(), '2.5.0');
      expect(tester.takeException(), isNull);

      await tester.tap(_notes);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isStateError);
    }, variant: ios);

    testWidgets('notes that cannot open are kept for the next launch',
        (tester) async {
      SharedPreferences.setMockInitialValues({_seenKey: '2.4.2'});
      final whatsNew = _BrokenPresent();
      await launch(tester, whatsNew, '2.5.0');
      expect(tester.takeException(), isStateError);
      expect(await stored(_seenKey), '2.4.2');

      whatsNew.broken = false;
      await launch(tester, whatsNew, '2.5.0');
      expect(_notes, findsOneWidget);
    }, variant: ios);
  });

  group('calling it directly', () {
    testWidgets('showIfUpdated completes once the notes are open',
        (tester) async {
      SharedPreferences.setMockInitialValues({_seenKey: '2.4.2'});
      await launch(tester, _TestWhatsNew(ready: false), '2.5.0');
      final BuildContext context = tester.element(find.text('home'));
      final whatsNew = _TestWhatsNew();

      bool? shown;
      unawaited(whatsNew.showIfUpdated(context).then((v) => shown = v));
      await tester.pumpAndSettle();
      expect(_notes, findsOneWidget);
      expect(shown, isTrue);
      expect(await stored(_seenKey), '2.5.0');

      await tester.tap(_notes);
      await tester.pumpAndSettle();
      expect(await whatsNew.showIfUpdated(context), isFalse);
      expect(_notes, findsNothing);
    }, variant: ios);

    testWidgets('two calls at once open the notes once', (tester) async {
      SharedPreferences.setMockInitialValues({_seenKey: '2.4.2'});
      await launch(tester, _TestWhatsNew(ready: false), '2.5.0');
      final BuildContext context = tester.element(find.text('home'));
      unawaited(_TestWhatsNew().showIfUpdated(context));
      unawaited(_TestWhatsNew().showIfUpdated(context));
      await tester.pumpAndSettle();

      expect(_notes, findsOneWidget);
    }, variant: ios);

    testWidgets('start() called twice at once runs one hook', (tester) async {
      install('2.5.0');
      final whatsNew = _TestWhatsNew();
      await Future.wait([whatsNew.start(), whatsNew.start()]);

      expect(whatsNew.log, ['installed 2.5.0']);
      expect(AppChangelog.isNewInstall, isTrue);
    }, variant: ios);

    testWidgets('showAll lists releases up to the installed version',
        (tester) async {
      await launch(tester, _TestWhatsNew(), '2.5.0');
      unawaited(_TestWhatsNew().showAll(tester.element(find.text('home'))));
      await tester.pumpAndSettle();

      expect(find.textContaining('2.5.0, 2.4.2, 2.4.1:'), findsOneWidget);
    }, variant: ios);

    testWidgets('showAll opens nothing when there are no notes',
        (tester) async {
      changelog = '## 2.5.0';
      await launch(tester, _TestWhatsNew(), '2.5.0');
      await _TestWhatsNew().showAll(tester.element(find.text('home')));
      await tester.pumpAndSettle();

      expect(_notes, findsNothing);
      tester.takeException();
    }, variant: ios);
  });

  group('changing the defaults', () {
    testWidgets('preview shows the newest release and stores nothing',
        (tester) async {
      final whatsNew = _TestWhatsNew();
      for (var i = 0; i < 2; i++) {
        await launch(tester, whatsNew, '2.5.0', preview: true);
        expect(find.text('2.6.0: Not released yet'), findsOneWidget);
      }

      expect(whatsNew.log, isEmpty);
      expect(await stored(_seenKey), isNull);
    }, variant: ios);

    testWidgets('its own storage and changelog', (tester) async {
      final whatsNew = _CustomStorage();
      await launch(tester, whatsNew, '2.5.0');

      expect(find.text('2.5.0: From the server'), findsOneWidget);
      expect(whatsNew.values, {_seenKey: '2.5.0', _launchedKey: '2.5.0'});
      expect(await stored(_seenKey), isNull);
      expect(await stored(_launchedKey), isNull);
    }, variant: ios);

    testWidgets('a bottom sheet in place of a dialog', (tester) async {
      SharedPreferences.setMockInitialValues({_seenKey: '2.4.2'});
      await launch(tester, _Sheet(), '2.5.0');

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(_notes, findsOneWidget);
    }, variant: ios);

    testWidgets('the notes keep the theme of the screen they open over',
        (tester) async {
      SharedPreferences.setMockInitialValues({_seenKey: '2.4.2'});
      await launch(tester, _TestWhatsNew(ready: false), '2.5.0');
      const seed = Color(0xFF00AA55);
      await tester.pumpWidget(
        MaterialApp(
          home: Theme(
            data: ThemeData(primaryColor: seed),
            child: const Text('themed'),
          ),
        ),
      );
      unawaited(
        _TestWhatsNew().showIfUpdated(tester.element(find.text('themed'))),
      );
      await tester.pumpAndSettle();

      expect(Theme.of(tester.element(_notes)).primaryColor, seed);
    }, variant: ios);
  });
}
