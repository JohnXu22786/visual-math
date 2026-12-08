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
  late final AnimationController _orbit = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 28),
  )..repeat();

  @override
  void dispose() {
    _orbit.dispose();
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
      backgroundColor: const Color(0xFF070B17),
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(-.08, -.38),
            radius: 1.22,
            colors: [Color(0xFF14203D), Color(0xFF0A1122), Color(0xFF070B17)],
            stops: [0, .56, 1],
          ),
        ),
        child: Stack(
          children: [
            const Positioned.fill(
              child: CustomPaint(painter: _StarFieldPainter()),
            ),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth > constraints.maxHeight;
                  return SingleChildScrollView(
                    key: const ValueKey('startup-content-scroll'),
                    padding: EdgeInsets.symmetric(
                      horizontal: wide ? 44 : 22,
                      vertical: 24,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: math.max(0, constraints.maxHeight - 48),
                          maxWidth: 1200,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _BrandHeader(
                              key: const ValueKey('startup-brand-header'),
                              versionLabel: widget.versionLabel,
                              appIcon: widget.appIcon,
                            ),
                            const SizedBox(height: 22),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 1120),
                              child: wide
                                  ? _wideContent(progress)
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

  Widget _wideContent(double? progress) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(
        flex: 11,
        child: SizedBox(
          key: const ValueKey('startup-artwork'),
          height: 440,
          child: AnimatedBuilder(
            animation: _orbit,
            builder: (context, _) =>
                _OrbitIllustration(angle: _orbit.value * math.pi * 2),
          ),
        ),
      ),
      const SizedBox(width: 22),
      Expanded(flex: 10, child: _statusPanel(progress)),
    ],
  );

  Widget _narrowContent(double? progress) => Column(
    children: [
      SizedBox(
        key: const ValueKey('startup-artwork'),
        height: 250,
        child: AnimatedBuilder(
          animation: _orbit,
          builder: (context, _) =>
              _OrbitIllustration(angle: _orbit.value * math.pi * 2),
        ),
      ),
      const SizedBox(height: 10),
      _statusPanel(progress),
    ],
  );

  Widget _statusPanel(double? progress) => _GlassPanel(
    key: const ValueKey('startup-status-panel'),
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Eyebrow(label: widget.isEnglish ? 'STARTUP SEQUENCE' : '启动准备'),
          const SizedBox(height: 10),
          Text(
            widget.isEnglish
                ? 'Preparing your\nmath workspace'
                : '正在准备\n数学工作空间',
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              color: const Color(0xFFF0F3FF),
              height: 1.13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              const _PulseDot(),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.status,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: const Color(0xFF9DEDE0),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                progress == null ? '…' : '${(progress * 100).round()}%',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: const Color(0xFFC7D1E7),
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
                minHeight: 7,
                backgroundColor: const Color(0xFF29334A),
                valueColor: const AlwaysStoppedAnimation(Color(0xFF70E3D1)),
              ),
            ),
          ),
          if (widget.message != null && widget.message!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              widget.message!,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: const Color(0xFF9EAAC1), height: 1.45),
            ),
          ],
          if (widget.checks.isNotEmpty) ...[
            const SizedBox(height: 22),
            const Divider(color: Color(0x243E5373), height: 1),
            const SizedBox(height: 8),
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
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 1120),
    child: Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0x6683DCCF)),
            color: const Color(0x1D76DCCA),
          ),
          child: appIcon == null
              ? const Icon(
                  Icons.functions_rounded,
                  color: Color(0xFF9DEDE0),
                  size: 22,
                )
              : ClipRRect(
                  borderRadius: BorderRadius.circular(11),
                  child: Image(image: appIcon!, fit: BoxFit.cover),
                ),
        ),
        const SizedBox(width: 12),
        Text(
          'VISUAL MATH',
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: const Color(0xFFE6EDFC),
            fontWeight: FontWeight.w700,
            letterSpacing: 2.1,
          ),
        ),
        const Spacer(),
        if (versionLabel != null)
          Flexible(
            child: Text(
              versionLabel!,
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: const Color(0xFF8492AC)),
            ),
          ),
      ],
    ),
  );
}

class _OrbitIllustration extends StatelessWidget {
  const _OrbitIllustration({required this.angle});

  final double angle;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _OrbitPainter(angle),
    child: const SizedBox.expand(),
  );
}

class _OrbitPainter extends CustomPainter {
  const _OrbitPainter(this.angle);

  final double angle;

  @override
  void paint(Canvas canvas, Size size) {
    final shortest = math.min(size.width, size.height);
    final center = Offset(size.width * .5, size.height * .49);
    final radius = shortest * .315;
    const accents = [Color(0xFF72E8D7), Color(0xFFA293FF), Color(0xFFFFC37A)];
    for (var lane = 0; lane < accents.length; lane++) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(angle * .1 + lane * math.pi / 3);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: radius * 2,
          height: radius * .76,
        ),
        Paint()
          ..color = accents[lane].withValues(alpha: .72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      canvas.restore();
    }
    const symbols = ['π', '√', '∞', 'x²', '∫', 'Δ'];
    for (var i = 0; i < symbols.length; i++) {
      final phase = angle + i * math.pi / 3;
      final tokenCenter =
          center + Offset(radius * math.cos(phase), radius * math.sin(phase));
      canvas.drawCircle(
        tokenCenter,
        20,
        Paint()..color = const Color(0xFF101B32),
      );
      canvas.drawCircle(
        tokenCenter,
        20,
        Paint()
          ..color = const Color(0xAA9BE7EE)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      _paintText(canvas, symbols[i], tokenCenter, 17, const Color(0xFFF0F5FF));
    }
    final coreRadius = shortest * .075;
    for (var i = 0; i < 3; i++) {
      canvas.drawCircle(
        center,
        coreRadius + i * 6,
        Paint()
          ..color = const Color(0xFFFFC37A).withValues(alpha: .78 - i * .2)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }
    canvas.drawCircle(
      center,
      coreRadius - 2,
      Paint()..color = const Color(0xFF0C1730),
    );
    _paintText(canvas, '∑', center, shortest * .105, const Color(0xFFFFE2AC));
  }

  void _paintText(
    Canvas canvas,
    String text,
    Offset center,
    double size,
    Color color,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: size,
          fontWeight: FontWeight.w600,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      center - Offset(painter.width / 2, painter.height / 2),
    );
  }

  @override
  bool shouldRepaint(covariant _OrbitPainter oldDelegate) =>
      oldDelegate.angle != angle;
}

class _StarFieldPainter extends CustomPainter {
  const _StarFieldPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = const Color(0x1178A6D1)
      ..strokeWidth = 1;
    for (var x = 48.0; x < size.width; x += 72) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = 48.0; y < size.height; y += 72) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final stars = Paint()..color = const Color(0x557DAFC8);
    for (var i = 0; i < 56; i++) {
      final x = ((i * 197 + 31) % 997) / 997 * size.width;
      final y = ((i * 89 + 23) % 991) / 991 * size.height;
      canvas.drawCircle(Offset(x, y), i % 5 == 0 ? 1.6 : .9, stars);
    }
  }

  @override
  bool shouldRepaint(covariant _StarFieldPainter oldDelegate) => false;
}

class _GlassPanel extends StatelessWidget {
  const _GlassPanel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: const Color(0xD910192C),
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: const Color(0x333F5B7C)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x30000000),
          blurRadius: 35,
          offset: Offset(0, 18),
        ),
      ],
    ),
    child: child,
  );
}

class _Eyebrow extends StatelessWidget {
  const _Eyebrow({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Text(
    label,
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      color: const Color(0xFFA293FF),
      fontWeight: FontWeight.w700,
      letterSpacing: 1.8,
    ),
  );
}

class _PulseDot extends StatelessWidget {
  const _PulseDot();

  @override
  Widget build(BuildContext context) => Container(
    width: 9,
    height: 9,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: const Color(0xFF72E8D7),
      boxShadow: const [BoxShadow(color: Color(0x9972E8D7), blurRadius: 9)],
    ),
  );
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
        const Color(0xFF8591A8),
        '等待中',
        'Waiting',
      ),
      StartupCheckStatus.running => (
        Icons.sync_rounded,
        const Color(0xFF72E8D7),
        '进行中',
        'In progress',
      ),
      StartupCheckStatus.complete => (
        Icons.check_circle_rounded,
        const Color(0xFF72E8D7),
        '已完成',
        'Complete',
      ),
      StartupCheckStatus.warning => (
        Icons.warning_amber_rounded,
        const Color(0xFFFFC37A),
        '需留意',
        'Attention',
      ),
      StartupCheckStatus.failed => (
        Icons.error_outline_rounded,
        const Color(0xFFFF8E9B),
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
                      ?.copyWith(color: const Color(0xFFE0E7F6)),
                ),
                if (item.detail != null && item.detail!.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    item.detail!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: const Color(0xFF929FB6),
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
    isEnglish ? 'A clear space to explore mathematical ideas' : '在清晰的空间中探索数学',
    textAlign: TextAlign.center,
    style: Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: const Color(0xFF78869F), letterSpacing: .25),
  );
}
