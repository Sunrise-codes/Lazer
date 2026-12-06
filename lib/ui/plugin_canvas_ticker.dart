const double kPluginCanvasFpsMin = 1;
const double kPluginCanvasFpsMax = 500;
const double kPluginCanvasFpsDefault = kPluginCanvasFpsMax;

double normalizePluginCanvasFps(double fps) {
  if (!fps.isFinite) return kPluginCanvasFpsDefault;
  return fps.clamp(kPluginCanvasFpsMin, kPluginCanvasFpsMax).roundToDouble();
}

class PluginCanvasFrameScheduler {
  double? _fps;
  Duration? _nextFrame;

  bool shouldDispatch(Duration elapsed, double fps) {
    final double nextFps = normalizePluginCanvasFps(fps);
    if (_fps != nextFps) {
      _fps = nextFps;
      _nextFrame = elapsed;
    }

    final Duration? nextFrame = _nextFrame;
    if (nextFrame != null && elapsed < nextFrame) return false;

    final int intervalMicros = (Duration.microsecondsPerSecond / nextFps)
        .round();
    _nextFrame =
        elapsed +
        Duration(microseconds: intervalMicros < 1 ? 1 : intervalMicros);
    return true;
  }

  void reset() {
    _fps = null;
    _nextFrame = null;
  }
}
