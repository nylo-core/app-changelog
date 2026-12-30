import 'dart:async';

import 'package:flutter/widgets.dart';

import '../app_changelog.dart';
import '../changelog_release.dart';
import '../changelog_tracker.dart';
import '../runtime/runtime_flutter.dart' as runtime;
import '../version_comparator.dart';

/// What an app does after an install or an update, and how it shows its
/// release notes.
///
/// ```dart
/// class AppWhatsNew extends WhatsNew {
///   @override
///   Widget whatsNew(BuildContext context, List<PlatformRelease> releases) {
///     return AlertDialog(
///       title: const Text("What's new"),
///       content: Text(releases.notes.join('\n')),
///     );
///   }
/// }
/// ```
///
/// Wrap the first screen in a `WhatsNewScope` to show the notes there, or
/// call [showIfUpdated] at the right moment yourself.
///
/// Updating and seeing the notes are separate events. [appInstalled] and
/// [appUpdated] run once each, while the notes wait until they can be shown.
///
/// Nothing here throws. Errors, such as a malformed changelog, are passed to
/// [FlutterError.reportError], so the app always opens.
abstract class WhatsNew {
  /// Creates a What's New.
  const WhatsNew();

  static const String _launchedKey = 'app_changelog.launched_version';

  /// Stored in place of a version while [appInstalled] hasn't finished.
  static const String _installPending = 'new';

  /// Stored in place of a version while [appUpdated] hasn't finished and the
  /// version people came from isn't known.
  static const String _updatePending = 'unknown';

  /// Tracking that is still starting, so calls made together share it.
  static Future<void>? _tracking;

  /// The hooks run for a launch, so they run once however often it's asked.
  static final Expando<Future<void>> _hooks = Expando();

  /// The launches whose notes have been opened.
  static final Expando<bool> _opened = Expando();

  /// Forgets this launch, so a test can start another.
  @visibleForTesting
  static void reset() {
    _tracking = null;
    resetTracking();
  }

  /// Runs on the first launch after the app is installed.
  ///
  /// If it throws, it runs again on the next launch, so it should be safe to
  /// repeat.
  FutureOr<void> appInstalled(AppVersion version) {}

  /// Runs on the first launch after the app is updated to [to].
  ///
  /// [from] is the last version that ran, or `null` if it isn't known. If
  /// this throws, it runs again on the next launch, so it should be safe to
  /// repeat.
  FutureOr<void> appUpdated(AppVersion? from, AppVersion to) {}

  /// Builds the notes for [releases]: every release the user missed, newest
  /// first. `releases.notes` lists their notes without repeats.
  ///
  /// Close it with `Navigator.pop(context)`.
  Widget whatsNew(BuildContext context, List<PlatformRelease> releases);

  /// Whether the notes can be shown now. Return `false` to keep them for a
  /// later launch, such as while someone is signing up.
  FutureOr<bool> canShow(BuildContext context) => true;

  /// Shows [child], the widget from [whatsNew], and completes when it closes.
  ///
  /// It's a dialog by default. Override this to use a bottom sheet or a page.
  Future<void> present(BuildContext context, Widget child) {
    final CapturedThemes themes = InheritedTheme.capture(
      from: context,
      to: Navigator.of(context, rootNavigator: true).context,
    );
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      pageBuilder: (_, __, ___) =>
          SafeArea(child: Center(child: themes.wrap(child))),
    );
  }

  /// Whether this person had the app before it tracked versions, so they
  /// count as updated rather than new.
  ///
  /// Android records when an app was installed and updated, so it's worked
  /// out there. Other platforms don't, and return `false`. Override this with
  /// something the app already stores, such as a finished sign-up.
  Future<bool> isExistingInstall() => runtime.wasUpdatedSinceInstall();

  /// Loads the changelog. Reads the `CHANGELOG.md` asset by default.
  Future<AppChangelog> loadChangelog() => AppChangelog.load();

  /// Reads the value stored under [key]. Uses `shared_preferences` by
  /// default. Override [write] too.
  Future<String?> read(String key) => runtime.readStoredValue(key);

  /// Stores [value] under [key]. Uses `shared_preferences` by default.
  /// Override [read] too.
  Future<void> write(String key, String value) =>
      runtime.writeStoredValue(key, value);

  /// Works out whether this launch follows an install or an update, and runs
  /// [appInstalled] or [appUpdated] if it does.
  ///
  /// `WhatsNewScope` and [showIfUpdated] call this. Call it before `runApp`
  /// only if the hooks have to run before the first screen. If the app has
  /// already called [AppChangelog.track], that tracking is used.
  Future<void> start() async {
    try {
      if (currentTracker == null) {
        await (_tracking ??= AppChangelog.track(
          read: read,
          write: write,
          isExistingInstall: isExistingInstall,
        ).whenComplete(() => _tracking = null));
      }
      final ChangelogTracker tracker = currentTracker!;
      await (_hooks[tracker] ??= _runHooks(tracker));
    } catch (error, stack) {
      _report(error, stack, 'while checking for an update');
    }
  }

  /// Opens the notes this person hasn't seen, and returns whether there was
  /// anything to show.
  ///
  /// It completes once they're open rather than closed, so a screen that is
  /// still loading isn't held up. To do something after they close, override
  /// [present].
  ///
  /// Use this in place of `WhatsNewScope` when the app shows several things
  /// at launch and has to choose the order.
  Future<bool> showIfUpdated(BuildContext context) async {
    ChangelogTracker? tracker;
    try {
      await start();
      tracker = currentTracker;
      if (tracker == null || !tracker.didUpdate) return false;

      final List<PlatformRelease> releases =
          tracker.unseenReleases(await loadChangelog());
      if (releases.isEmpty || !context.mounted) return false;
      if (!await canShow(context) || !context.mounted) return false;

      // Nothing is awaited between this check and opening the notes, so two
      // calls can't both open them.
      if (_opened[tracker] ?? false) return false;
      _opened[tracker] = true;
      unawaited(
        _present(context, releases).catchError(
          (Object error, StackTrace stack) =>
              _report(error, stack, "while showing what's new"),
        ),
      );
    } catch (error, stack) {
      if (tracker != null) _opened[tracker] = null;
      _report(error, stack, "while showing what's new");
      return false;
    }

    try {
      await tracker.markVersionSeen();
    } catch (error, stack) {
      _report(error, stack, 'while storing the version seen');
    }
    return true;
  }

  /// Shows every release up to the installed version, such as from a "What's
  /// new" row in settings. Completes when it's closed.
  Future<void> showAll(BuildContext context) async {
    try {
      final AppChangelog changelog = await loadChangelog();
      final installed = AppVersion.parse(await runtime.installedVersion());
      if (!context.mounted) return;
      await _presentAny(context, [
        for (final PlatformRelease release in _withNotes(changelog))
          if (release.version <= installed &&
              (installed.isPreRelease || !release.version.isPreRelease))
            release,
      ]);
    } catch (error, stack) {
      _report(error, stack, "while showing what's new");
    }
  }

  /// Shows the newest release in the changelog, whether or not it has been
  /// seen, to try out the design. Nothing is stored.
  Future<void> showPreview(BuildContext context) async {
    try {
      final AppChangelog changelog = await loadChangelog();
      if (!context.mounted) return;
      await _presentAny(context, _withNotes(changelog).take(1).toList());
    } catch (error, stack) {
      _report(error, stack, "while previewing what's new");
    }
  }

  Iterable<PlatformRelease> _withNotes(AppChangelog changelog) => changelog
      .releasesFor(AppChangelog.currentPlatform)
      .where((release) => !release.isEmpty);

  Future<void> _presentAny(
    BuildContext context,
    List<PlatformRelease> releases,
  ) async {
    if (releases.isNotEmpty) await _present(context, releases);
  }

  Future<void> _present(BuildContext context, List<PlatformRelease> releases) =>
      present(
        context,
        Builder(builder: (context) => whatsNew(context, releases)),
      );

  /// Runs the hook for this launch, if there is one.
  ///
  /// The last version that ran is kept apart from the last version whose
  /// notes were seen, since the notes may have to wait for a later launch.
  Future<void> _runHooks(ChangelogTracker tracker) async {
    final String? stored = await read(_launchedKey);
    final AppVersion? last =
        stored == null ? tracker.previousVersion : AppVersion.tryParse(stored);
    final bool isInstall =
        stored == _installPending || (stored == null && tracker.isNewInstall);
    if (!isInstall && last != null && tracker.version <= last) return;

    // Kept until the hook finishes, so one that fails runs again.
    await write(
      _launchedKey,
      isInstall ? _installPending : last?.toString() ?? _updatePending,
    );
    try {
      if (isInstall) {
        await appInstalled(tracker.version);
      } else {
        await appUpdated(last, tracker.version);
      }
    } catch (error, stack) {
      _report(
        error,
        stack,
        'while running ${isInstall ? 'appInstalled' : 'appUpdated'}',
      );
      return;
    }
    await write(_launchedKey, tracker.version.toString());
  }

  static void _report(Object error, StackTrace stack, String context) =>
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'app_changelog',
          context: ErrorDescription(context),
        ),
      );
}

/// The notes of several releases as one list.
extension PlatformReleaseNotes on List<PlatformRelease> {
  /// Every release's notes in order, without repeating a line such as "Bug
  /// fixes and improvements".
  List<String> get notes =>
      {for (final release in this) ...release.notes}.toList();
}
