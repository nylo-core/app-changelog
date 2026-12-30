import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'whats_new.dart';

/// Shows an app's release notes over [child] after an update.
///
/// Wrap the first screen people reach once they're in the app, rather than a
/// splash or sign-in screen:
///
/// ```dart
/// home: WhatsNewScope(
///   AppWhatsNew(),
///   child: const HomePage(),
/// ),
/// ```
///
/// It has to be below the app's `Navigator`, which is where screens are.
class WhatsNewScope extends StatefulWidget {
  /// Creates a scope that shows [whatsNew] over [child].
  const WhatsNewScope(
    this.whatsNew, {
    super.key,
    required this.child,
    this.preview = false,
  });

  /// What to show, and the hooks to run.
  final WhatsNew whatsNew;

  /// The app's first screen.
  final Widget child;

  /// Shows the newest release's notes every time, to try out the design.
  /// Ignored in release builds.
  final bool preview;

  @override
  State<WhatsNewScope> createState() => _WhatsNewScopeState();
}

class _WhatsNewScopeState extends State<WhatsNewScope> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        widget.preview && !kReleaseMode
            ? widget.whatsNew.showPreview(context)
            : widget.whatsNew.showIfUpdated(context),
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
