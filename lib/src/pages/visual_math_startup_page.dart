import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The presentation state of one startup check.
///
/// This model is deliberately passive: the host application owns the checks
/// and passes their current state to [VisualMathStartupPage].
enum StartupCheckStatus { waiting, running, complete, warning, failed }

/// A single check row shown by [VisualMathStartupPage].
@immutable
class StartupCheckItem {
  const StartupCheckItem({
    required this.label,
    required this.status,
    this.detail,
  });

  final String label;
  final StartupCheckStatus status;
  final String? detail;
}

/// A full-screen, host-driven presentation for startup progress.
///
/// This widget does not perform checks, access storage, or decide when startup
/// is complete. Pass [progress], [status], and [checks] from the host's startup
/// coordinator. Keeping those values injected leaves this page usable with a
/// future native or web startup implementation.
class VisualMathStartupPage extends StatefulWidget {
  const VisualMathStartupPage({
    super.key,
    required this.progress,
    required this.status,
    required this.checks,
    this.isEnglish = false,
    this.appIcon,
    this.message,
    this.versionLabel,
    this.actionLabel,
    this.onAction,
  });

  /// Overall progress in the inclusive range 0 to 1, or null for indeterminate.
  final double? progress;

  /// The primary status shown beneath the page title.
  final String status;

  /// Current visible check rows, supplied by the host.
  final List<StartupCheckItem> checks;

  /// Whether page-owned copy should be shown in English. Chinese is the
  /// default to match the Visual Math example's default language.
  final bool isEnglish;

  /// Optional app icon supplied by the host, such as an [AssetImage].
  ///
  /// Reusable-library consumers may omit it to use the built-in math symbol.
  final ImageProvider<Object>? appIcon;

  /// Optional supporting copy for the current status.
  final String? message;

  /// Optional small version or environment label shown in the footer.
  final String? versionLabel;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  State<VisualMathStartupPage> createState() => _VisualMathStartupPageState();
}

class _VisualMathStartupPageState extends State<VisualMathStartupPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _phase = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 10),
  )..repeat();

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = widget.progress == null
        ? null
        : widget.progress!.isFinite
        ? widget.progress!.clamp(0.0, 1.0)
        : null;
    return Scaffold(
      backgroundColor: const Color(0xFFF6F7FE),
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(-.54, -.3),
            radius: 1.22,
            colors: [Color(0xFFDEE5FF), Color(0xFFF2F5FF), Color(0xFFF6F7FE)],
            stops: [0, .56, 1],
          ),
        ),
        child: Stack(
          children: [
            const Positioned.fill(
              child: CustomPaint(painter: _DotGridPainter()),
            ),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth > constraints.maxHeight;
                  return SingleChildScrollView(
                    key: const ValueKey('startup-content-scroll'),
                    padding: EdgeInsets.symmetric(
                      horizontal: wide && constraints.maxWidth >= 700 ? 44 : 22,
                      vertical: 24,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: math.max(0, constraints.maxHeight - 48),
                          maxWidth: 990,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _BrandHeader(
                              key: const ValueKey('startup-brand-header'),
                              versionLabel: widget.versionLabel,
                              appIcon: widget.appIcon,
                            ),
                            const SizedBox(height: 12),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 990),
                              child: wide
                                  ? _wideContent(
                                      progress,
                                      constraints.maxHeight,
                                    )
                                  : _narrowContent(progress),
                            ),
                            const SizedBox(height: 28),
                            _FooterNote(
                              key: const ValueKey('startup-footer'),
                              isEnglish: widget.isEnglish,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _wideContent(double? progress, double height) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(flex: 12, child: _artwork((height - 110).clamp(160.0, 440.0))),
      const SizedBox(width: 22),
      Expanded(flex: 10, child: _statusPanel(progress)),
    ],
  );

  Widget _artwork(double height) => RepaintBoundary(
    child: CustomPaint(
      key: const ValueKey('startup-artwork'),
      painter: _RibbonPainter(_phase),
      size: Size(double.infinity, height),
    ),
  );

  Widget _narrowContent(double? progress) => Column(
    children: [
      _artwork(260),
      const SizedBox(height: 10),
      _statusPanel(progress),
    ],
  );

  Widget _statusPanel(double? progress) => ConstrainedBox(
    key: const ValueKey('startup-status-panel'),
    constraints: const BoxConstraints(maxWidth: 420),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              TextSpan(
                text: 'Visual ',
                style: TextStyle(
                  color: Color(0xFF13204B),
                  fontSize: 74,
                  height: 1.1,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -3.6,
                ),
                children: [
                  TextSpan(
                    text: 'Math',
                    style: TextStyle(
                      color: Color(0xFF3646DA),
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 30),
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.status,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: const Color(0xFF29396A),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (progress != null)
                Text(
                  '${(progress * 100).round()}%',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: const Color(0xFF3646DA),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Semantics(
            label: widget.isEnglish ? 'Startup progress' : '启动进度',
            value: progress == null
                ? (widget.isEnglish ? 'In progress' : '进行中')
                : '${(progress * 100).round()}%',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                backgroundColor: const Color(0xFFDCE1F5),
                valueColor: const AlwaysStoppedAnimation(Color(0xFF3646DA)),
              ),
            ),
          ),
          if (widget.message != null && widget.message!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              widget.message!,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: const Color(0xFF526080), height: 1.45),
            ),
          ],
          if (widget.checks.isNotEmpty) ...[
            const SizedBox(height: 22),

            for (var i = 0; i < widget.checks.length; i++) ...[
              _CheckRow(item: widget.checks[i], isEnglish: widget.isEnglish),
              if (i != widget.checks.length - 1)
                const Divider(color: Color(0x1C3E5373), height: 1),
            ],
          ],
          if (widget.onAction != null && widget.actionLabel != null) ...[
            const SizedBox(height: 18),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonal(
                onPressed: widget.onAction,
                child: Text(widget.actionLabel!),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class _BrandHeader extends StatelessWidget {
  const _BrandHeader({super.key, this.versionLabel, this.appIcon});

  final String? versionLabel;
  final ImageProvider<Object>? appIcon;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: appIcon == null
            ? const Icon(
                Icons.functions_rounded,
                color: Color(0xFF3646DA),
                size: 34,
              )
            : Image(image: appIcon!, width: 34, height: 34),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Text(
          'VISUAL MATH',
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: const Color(0xFF263568),
            fontWeight: FontWeight.w800,
            letterSpacing: 2.1,
          ),
        ),
      ),
      if (versionLabel != null)
        Flexible(
          child: Text(
            versionLabel!,
            textAlign: TextAlign.end,
            style: const TextStyle(color: Color(0xFF586482)),
          ),
        ),
    ],
  );
}

class _RibbonPainter extends CustomPainter {
  _RibbonPainter(this.phase) : super(repaint: phase);

  final Animation<double> phase;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / 490, size.height / 440);
    final angle = phase.value * 2 * math.pi;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.rotate(-.43);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0x665364C4);
    const orbit = Rect.fromLTRB(-242, -125, 242, 125);
    canvas.drawOval(orbit, line);

    // Sweep tilted ellipses around a circle. The changing tilt gives the
    // ribbon a travelling twist without moving its centre.
    const count = 112;
    const section = Rect.fromLTRB(-90, -35, 90, 35);
    final fill = Paint();
    for (var i = 0; i < count; i++) {
      final t = 2 * math.pi * i / count;
      final color = Color.lerp(
        const Color(0xFF3522BA),
        const Color(0xFF00A8C6),
        (.5 + .5 * math.sin(2 * t - angle)),
      )!;
      canvas.save();
      canvas.rotate(t);
      canvas.translate(123, 0);
      canvas.rotate(t * 1.5 - angle);
      canvas.drawOval(section, fill..color = color.withValues(alpha: .065));
      canvas.drawOval(
        section,
        line
          ..color = color.withValues(alpha: .85)
          ..strokeWidth = 1.65,
      );
      canvas.restore();
    }

    final point = Offset(
      242 * math.cos(angle - .45),
      125 * math.sin(angle - .45),
    );
    canvas.drawCircle(
      point,
      15,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-.3, -.5),
          radius: .82,
          colors: [Color(0xFFFFD478), Color(0xFFFF6B36), Color(0xFFDE351B)],
        ).createShader(Rect.fromCircle(center: point, radius: 15)),
    );
    canvas.drawCircle(-point, 6, Paint()..color = const Color(0xFF3746DB));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RibbonPainter oldDelegate) => phase != oldDelegate.phase;
}

class _DotGridPainter extends CustomPainter {
  const _DotGridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final dot = Paint()..color = const Color(0x29313FA3);
    for (var x = 12.0; x < size.width; x += 24) {
      for (var y = 12.0; y < size.height; y += 24) {
        canvas.drawCircle(Offset(x, y), .85, dot);
      }
    }
  }

  @override
  bool shouldRepaint(_DotGridPainter oldDelegate) => false;
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({required this.item, required this.isEnglish});

  final StartupCheckItem item;
  final bool isEnglish;

  @override
  Widget build(BuildContext context) {
    final (icon, color, zhLabel, enLabel) = switch (item.status) {
      StartupCheckStatus.waiting => (
        Icons.more_horiz_rounded,
        const Color(0xFF586482),
        '等待中',
        'Waiting',
      ),
      StartupCheckStatus.running => (
        Icons.sync_rounded,
        const Color(0xFF087465),
        '进行中',
        'In progress',
      ),
      StartupCheckStatus.complete => (
        Icons.check_circle_rounded,
        const Color(0xFF087465),
        '已完成',
        'Complete',
      ),
      StartupCheckStatus.warning => (
        Icons.warning_amber_rounded,
        const Color(0xFF91580B),
        '需留意',
        'Attention',
      ),
      StartupCheckStatus.failed => (
        Icons.error_outline_rounded,
        const Color(0xFFB73544),
        '失败',
        'Failed',
      ),
    };
    final label = isEnglish ? enLabel : zhLabel;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 19, color: color),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.label,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: const Color(0xFF34416A)),
                ),
                if (item.detail != null && item.detail!.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    item.detail!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: const Color(0xFF526080),
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              label,
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _FooterNote extends StatelessWidget {
  const _FooterNote({super.key, required this.isEnglish});

  final bool isEnglish;

  @override
  Widget build(BuildContext context) => Text(
    isEnglish ? 'See the shape of mathematics' : '看见数学的形状',
    textAlign: TextAlign.center,
    style: Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: const Color(0xFF586482), letterSpacing: .25),
  );
}
