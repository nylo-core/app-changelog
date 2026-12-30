/// Shows people what's new after an update, and runs code once after an
/// install or an update.
///
/// ```dart
/// import 'package:app_changelog/whats_new.dart';
/// ```
///
/// Extend [WhatsNew] to say what people see, then wrap the first screen in a
/// [WhatsNewScope]. This library needs Flutter, so scripts run with
/// `dart run` should import `app_changelog.dart` instead.
library;

export 'app_changelog.dart';
export 'src/whats_new/whats_new.dart' show PlatformReleaseNotes, WhatsNew;
export 'src/whats_new/whats_new_scope.dart' show WhatsNewScope;
