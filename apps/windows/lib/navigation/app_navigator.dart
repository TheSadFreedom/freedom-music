import 'package:flutter/widgets.dart';

/// Root [MaterialApp] navigator. The player bar lives above it.
final appNavigatorKey = GlobalKey<NavigatorState>();

/// Named fullscreen editors — popped when lyrics / other overlays open.
const kMetadataEditorRoute = 'metadata-editor';
const kReleaseMetadataEditorRoute = 'release-metadata-editor';

/// A context that can open routes and dialogs.
///
/// The full player is painted outside the navigator, so its own context
/// cannot push a page or show a sheet. Fall back to the root overlay.
BuildContext navigatorContext(BuildContext context) {
  if (Navigator.maybeOf(context) != null) return context;
  final root = appNavigatorKey.currentState?.overlay?.context;
  if (root != null && root.mounted) return root;
  return context;
}

/// Closes track/release metadata editors so they don't sit under lyrics.
void dismissFullscreenEditors() {
  final nav = appNavigatorKey.currentState;
  if (nav == null || !nav.mounted) return;
  nav.popUntil((route) {
    final name = route.settings.name;
    return name != kMetadataEditorRoute &&
        name != kReleaseMetadataEditorRoute;
  });
}
