import 'package:flutter/material.dart';

import '../theme.dart';

/// Applies an animated shimmer sweep over its [child].
///
/// Uses [BlendMode.srcATop] so only the opaque pixels of [child] are tinted by
/// the moving gradient. Wrap only the placeholder shapes (not opaque card
/// backgrounds) to avoid the whole surface glowing.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});

  final Widget child;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = context.palette.panelAlt;
    final highlight = Color.alphaBlend(
      Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.12),
      base,
    );

    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) => LinearGradient(
            colors: [base, highlight, base],
            stops: const [0.35, 0.5, 0.65],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            transform: _SlidingGradientTransform(_controller.value),
          ).createShader(bounds),
          child: child,
        );
      },
    );
  }
}

class _SlidingGradientTransform extends GradientTransform {
  const _SlidingGradientTransform(this.slide);

  final double slide;

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) {
    return Matrix4.translationValues(
      bounds.width * (slide * 2 - 1) * 1.5,
      0,
      0,
    );
  }
}

/// A single placeholder shape used to build skeletons.
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height = 12,
    this.radius = 6,
    this.shape = BoxShape.rectangle,
  });

  final double? width;
  final double height;
  final double radius;
  final BoxShape shape;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: context.palette.panelAlt,
        shape: shape,
        borderRadius:
            shape == BoxShape.circle ? null : BorderRadius.circular(radius),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Chats list — a ListTile: avatar + name + last message + time/status dot.
// -----------------------------------------------------------------------------

class SkeletonChatList extends StatelessWidget {
  const SkeletonChatList({
    super.key,
    this.count = 6,
    this.padding = const EdgeInsets.all(16),
  });

  final int count;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: padding,
      itemCount: count,
      itemBuilder: (context, index) => const _SkeletonChatTile(),
    );
  }
}

class _SkeletonChatTile extends StatelessWidget {
  const _SkeletonChatTile();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const SkeletonBox(width: 40, height: 40, shape: BoxShape.circle),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                SkeletonBox(width: 130, height: 13),
                SizedBox(height: 8),
                SkeletonBox(width: 190, height: 11),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: const [
              SkeletonBox(width: 42, height: 10),
              SizedBox(height: 8),
              SkeletonBox(width: 8, height: 8, shape: BoxShape.circle),
            ],
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Chat thread — alternating left/right message bubbles.
// -----------------------------------------------------------------------------

class SkeletonChatBubbles extends StatelessWidget {
  const SkeletonChatBubbles({
    super.key,
    this.count = 6,
    this.padding = const EdgeInsets.all(16),
  });

  final int count;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (int i = 0; i < count; i++)
              Align(
                alignment:
                    i.isEven ? Alignment.centerLeft : Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SkeletonBox(
                    width: 130 + (i % 3) * 45,
                    height: 42,
                    radius: 14,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Lost persons — grid of cards: image on top + name/description/buttons below.
// -----------------------------------------------------------------------------

class SkeletonReportGrid extends StatelessWidget {
  const SkeletonReportGrid({super.key, this.count = 6});

  final int count;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth > 1000
            ? 3
            : constraints.maxWidth > 600
                ? 2
                : 1;

        return GridView.builder(
          padding: const EdgeInsets.only(bottom: 80),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: 16,
            crossAxisSpacing: 16,
            childAspectRatio: 0.78,
          ),
          itemCount: count,
          itemBuilder: (context, index) => const _SkeletonReportCard(),
        );
      },
    );
  }
}

class _SkeletonReportCard extends StatelessWidget {
  const _SkeletonReportCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.palette.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Image area
          Expanded(
            flex: 4,
            child: Shimmer(
              child: Container(color: context.palette.panelAlt),
            ),
          ),
          // Info area
          Expanded(
            flex: 5,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Shimmer(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: const [
                        Expanded(child: SkeletonBox(width: 90, height: 14)),
                        SizedBox(width: 4),
                        SkeletonBox(width: 54, height: 18, radius: 10),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const SkeletonBox(width: double.infinity, height: 10),
                    const SizedBox(height: 8),
                    const SkeletonBox(width: 160, height: 10),
                    const SizedBox(height: 10),
                    Row(
                      children: const [
                        SkeletonBox(width: 12, height: 12, radius: 3),
                        SizedBox(width: 4),
                        SkeletonBox(width: 130, height: 10),
                      ],
                    ),
                    const Spacer(),
                    Row(
                      children: const [
                        Expanded(child: SkeletonBox(height: 30, radius: 8)),
                        SizedBox(width: 4),
                        SkeletonBox(width: 34, height: 34, radius: 8),
                        SizedBox(width: 4),
                        SkeletonBox(width: 34, height: 34, radius: 8),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// User management (pending) — avatar + name/email/status + chips + buttons.
// -----------------------------------------------------------------------------

class SkeletonUserList extends StatelessWidget {
  const SkeletonUserList({
    super.key,
    this.count = 4,
    this.padding = const EdgeInsets.all(16),
  });

  final int count;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: padding,
      itemCount: count,
      itemBuilder: (context, index) => const _SkeletonUserCard(),
    );
  }
}

class _SkeletonUserCard extends StatelessWidget {
  const _SkeletonUserCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.palette.border),
      ),
      child: Shimmer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const SkeletonBox(width: 40, height: 40, shape: BoxShape.circle),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    SkeletonBox(width: 120, height: 15),
                    SizedBox(height: 7),
                    SkeletonBox(width: 170, height: 12),
                  ],
                ),
                const Spacer(),
                const SkeletonBox(width: 74, height: 24, radius: 20),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: const [
                _SkeletonChip(width: 84),
                _SkeletonChip(width: 96),
                _SkeletonChip(width: 110),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: const [
                SkeletonBox(width: 96, height: 36, radius: 8),
                SizedBox(width: 10),
                SkeletonBox(width: 110, height: 36, radius: 8),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SkeletonChip extends StatelessWidget {
  const _SkeletonChip({required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SkeletonBox(width: 14, height: 14, radius: 4),
        const SizedBox(width: 6),
        SkeletonBox(width: width, height: 12),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// User management (verified) — a DataTable.
// -----------------------------------------------------------------------------

class SkeletonDataTable extends StatelessWidget {
  const SkeletonDataTable({super.key, this.rows = 5});

  final int rows;

  static const List<double> _colWidths = [90, 160, 100, 90];

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.palette.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header row
          Shimmer(
            child: Container(
              color: context.palette.panelAlt,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              child: Row(
                children: [
                  for (final w in _colWidths) ...[
                    SkeletonBox(width: w, height: 12),
                    const SizedBox(width: 24),
                  ],
                ],
              ),
            ),
          ),
          for (int i = 0; i < rows; i++)
            const _SkeletonTableRow(widths: _colWidths),
        ],
      ),
    );
  }
}

class _SkeletonTableRow extends StatelessWidget {
  const _SkeletonTableRow({required this.widths});

  final List<double> widths;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      child: Row(
        children: [
          for (var i = 0; i < widths.length; i++) ...[
            SkeletonBox(width: widths[i] * 0.85, height: 12),
            if (i != widths.length - 1) const SizedBox(width: 24),
          ],
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// SOS — icon + type + status chip, info row, action buttons.
// -----------------------------------------------------------------------------

class SkeletonSOSList extends StatelessWidget {
  const SkeletonSOSList({
    super.key,
    this.count = 5,
    this.padding = const EdgeInsets.all(16),
  });

  final int count;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: padding,
      itemCount: count,
      itemBuilder: (context, index) => const _SkeletonSOSCard(),
    );
  }
}

class _SkeletonSOSCard extends StatelessWidget {
  const _SkeletonSOSCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: context.palette.border),
      ),
      child: Shimmer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: const [
                SkeletonBox(width: 20, height: 20, radius: 5),
                SizedBox(width: 8),
                SkeletonBox(width: 70, height: 14),
                Spacer(),
                SkeletonBox(width: 90, height: 24, radius: 20),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: const [
                _SkeletonChip(width: 96),
                _SkeletonChip(width: 110),
                _SkeletonChip(width: 70),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: const [
                SkeletonBox(width: 74, height: 30, radius: 6),
                SizedBox(width: 8),
                SkeletonBox(width: 130, height: 30, radius: 6),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// SOS responders — icon tile + name/email + trailing action.
// -----------------------------------------------------------------------------

class SkeletonResponderList extends StatelessWidget {
  const SkeletonResponderList({
    super.key,
    this.count = 5,
    this.padding = const EdgeInsets.all(16),
  });

  final int count;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: padding,
      itemCount: count,
      itemBuilder: (context, index) => const _SkeletonResponderCard(),
    );
  }
}

class _SkeletonResponderCard extends StatelessWidget {
  const _SkeletonResponderCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: context.palette.border),
      ),
      child: Shimmer(
        child: Row(
          children: [
            const SkeletonBox(width: 44, height: 44, radius: 10),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  SkeletonBox(width: 130, height: 14),
                  SizedBox(height: 8),
                  SkeletonBox(width: 170, height: 11),
                  SizedBox(height: 6),
                  SkeletonBox(width: 120, height: 10),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Alerts — icon tile + title/date + message + city/creator chips.
// -----------------------------------------------------------------------------

class SkeletonAlertList extends StatelessWidget {
  const SkeletonAlertList({
    super.key,
    this.count = 4,
    this.padding = const EdgeInsets.all(16),
  });

  final int count;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: padding,
      itemCount: count,
      separatorBuilder: (context, index) => const SizedBox(height: 12),
      itemBuilder: (context, index) => const _SkeletonAlertCard(),
    );
  }
}

class _SkeletonAlertCard extends StatelessWidget {
  const _SkeletonAlertCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.palette.border),
      ),
      child: Shimmer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SkeletonBox(width: 36, height: 36, radius: 8),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const [
                      SkeletonBox(width: 150, height: 15),
                      SizedBox(height: 8),
                      SkeletonBox(width: 96, height: 12),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                const SkeletonBox(width: 18, height: 18, radius: 5),
                const SizedBox(width: 8),
                const SkeletonBox(width: 18, height: 18, radius: 5),
              ],
            ),
            const SizedBox(height: 12),
            const SkeletonBox(width: double.infinity, height: 11),
            const SizedBox(height: 8),
            const SkeletonBox(width: 220, height: 11),
            const SizedBox(height: 12),
            Row(
              children: const [
                SkeletonBox(width: 90, height: 26, radius: 6),
                SizedBox(width: 8),
                SkeletonBox(width: 110, height: 26, radius: 6),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Environment — risk banner + grid of metric cards.
// -----------------------------------------------------------------------------

class SkeletonEnvironment extends StatelessWidget {
  const SkeletonEnvironment({super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth > 900
            ? 3
            : constraints.maxWidth > 600
                ? 2
                : 1;

        return SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              // Risk banner
              Shimmer(
                child: Container(
                  width: double.infinity,
                  height: 82,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 20, vertical: 16),
                  decoration: BoxDecoration(
                    color: context.palette.panel,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: context.palette.border),
                  ),
                  child: Row(
                    children: const [
                      SkeletonBox(width: 48, height: 48, radius: 10),
                      SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SkeletonBox(width: 120, height: 12),
                            SizedBox(height: 10),
                            SkeletonBox(width: 90, height: 22),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              GridView.count(
                crossAxisCount: crossAxisCount,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.2,
                children: List.generate(6, (_) => const _SkeletonEnvCard()),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SkeletonEnvCard extends StatelessWidget {
  const _SkeletonEnvCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.palette.border),
      ),
      child: Shimmer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: const [
                SkeletonBox(width: 24, height: 24, radius: 6),
                SizedBox(width: 8),
                SkeletonBox(width: 64, height: 12),
              ],
            ),
            const Spacer(),
            const SkeletonBox(width: 84, height: 26),
            const SizedBox(height: 8),
            const SkeletonBox(width: 110, height: 10),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Profile — header + stacked section cards.
// -----------------------------------------------------------------------------

class SkeletonProfile extends StatelessWidget {
  const SkeletonProfile({super.key});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Shimmer(child: SkeletonBox(width: 120, height: 22)),
          const SizedBox(height: 10),
          const Shimmer(child: SkeletonBox(width: 170, height: 13)),
          const SizedBox(height: 24),
          for (int i = 0; i < 3; i++) ...[
            const _SkeletonProfileSection(),
            const SizedBox(height: 16),
          ],
        ],
      ),
    );
  }
}

class _SkeletonProfileSection extends StatelessWidget {
  const _SkeletonProfileSection();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.palette.border),
      ),
      child: Shimmer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: const [
                SkeletonBox(width: 20, height: 20, radius: 5),
                SizedBox(width: 10),
                SkeletonBox(width: 140, height: 14),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: const [
                SkeletonBox(width: 42, height: 42, radius: 10),
                SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBox(width: 180, height: 14),
                      SizedBox(height: 8),
                      SkeletonBox(width: 120, height: 11),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            const SkeletonBox(width: double.infinity, height: 44, radius: 8),
            const SizedBox(height: 12),
            const SkeletonBox(width: double.infinity, height: 44, radius: 8),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Crowd monitor — a map area with floating control panels.
// -----------------------------------------------------------------------------

class SkeletonMapScreen extends StatelessWidget {
  const SkeletonMapScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Map placeholder
        Positioned.fill(
          child: Shimmer(
            child: Container(color: context.palette.panelAlt),
          ),
        ),
        // Top-left floating chip
        Positioned(
          top: 16,
          left: 16,
          child: Shimmer(
            child: Container(
              width: 150,
              height: 44,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: context.palette.panel,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: context.palette.border),
              ),
              child: const SkeletonBox(width: 110, height: 14),
            ),
          ),
        ),
        // Bottom control panel
        Positioned(
          left: 16,
          right: 16,
          bottom: 16,
          child: Shimmer(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: context.palette.panel,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: context.palette.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: const [
                      SkeletonBox(width: 120, height: 14),
                      Spacer(),
                      SkeletonBox(width: 60, height: 14),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const SkeletonBox(width: double.infinity, height: 42, radius: 8),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
