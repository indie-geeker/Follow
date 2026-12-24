import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Paints the native Android window in the app's background color.
///
/// The window shows through while Android resizes the Flutter surface, for
/// example when the keyboard opens. Its default follows the system theme, so a
/// dark app on a light system would flash white.
class WindowBackground extends StatefulWidget {
  const WindowBackground({super.key, required this.color, required this.child});

  static const channel = MethodChannel('com.indiegeeker.follow/window');

  final Color color;
  final Widget child;

  @override
  State<WindowBackground> createState() => _WindowBackgroundState();
}

class _WindowBackgroundState extends State<WindowBackground> {
  @override
  void initState() {
    super.initState();
    _apply();
  }

  @override
  void didUpdateWidget(WindowBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.color != widget.color) _apply();
  }

  Future<void> _apply() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await WindowBackground.channel.invokeMethod<void>(
        'setBackgroundColor',
        widget.color.toARGB32(),
      );
    } on MissingPluginException {
      // Headless tests have no native window.
    } on PlatformException catch (error) {
      debugPrint('Failed to set the window background: $error');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
