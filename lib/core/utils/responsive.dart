import 'package:flutter/material.dart';

/// Screen-size helpers used by the redesign (phase 1).
///
/// compact: narrow phones (< 360dp, e.g. 320dp devices)
/// regular: normal phones
/// wide:    large phones in landscape / tablets (>= 600dp)
enum ScreenSize { compact, regular, wide }

extension ResponsiveContext on BuildContext {
  double get screenWidth => MediaQuery.sizeOf(this).width;

  ScreenSize get screenSize {
    final w = screenWidth;
    if (w < 360) return ScreenSize.compact;
    if (w < 600) return ScreenSize.regular;
    return ScreenSize.wide;
  }

  bool get isCompact => screenSize == ScreenSize.compact;

  /// Horizontal page padding that breathes on big screens, stays tight on
  /// small ones.
  double get pagePadding => switch (screenSize) {
    ScreenSize.compact => 12,
    ScreenSize.regular => 16,
    ScreenSize.wide => 24,
  };
}

/// Pins a bottom action (the main button of a screen) inside the thumb zone,
/// above the gesture bar, with a divider on top. Use as
/// `Scaffold(bottomNavigationBar: BottomActionBar(child: ...))`.
class BottomActionBar extends StatelessWidget {
  final Widget child;
  const BottomActionBar({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 8,
      shadowColor: Colors.black26,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 8),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            context.pagePadding,
            12,
            context.pagePadding,
            12,
          ),
          child: child,
        ),
      ),
    );
  }
}
