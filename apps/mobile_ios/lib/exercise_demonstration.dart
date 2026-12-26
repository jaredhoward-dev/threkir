import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import 'exercise_demo_gate.dart';
import 'exercise_demo_pose.dart';
import 'exercise_demos.dart';
import 'l10n/gen/app_localizations.dart';
import 'session_steps.dart';

/// The session player's demonstration for [step]
/// (docs/features/exercise_demos.md): null while the gate is off or the
/// movement's name matches no entry, so the player keeps its usual layout.
Widget? sessionExerciseDemonstration(BuildContext context, SessionStep step) {
  final demo = exerciseDemoFor(step.movementName);
  if (demo == null) return null;
  return ExerciseDemonstration(key: ValueKey(demo.howTo.id), demo: demo);
}

/// The moving figure for one movement, with the way to its how-to text under
/// it.
class ExerciseDemonstration extends StatelessWidget {
  const ExerciseDemonstration({super.key, required this.demo});

  final ExerciseDemo demo;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: ExerciseDemoFigure(
            movement: demo.movement,
            label: demo.howTo.figureLabel,
          ),
        ),
        TextButton(
          key: const Key('exercise-demo-how-to'),
          onPressed: () => showExerciseHowTo(context, demo),
          child: Text(l10n.exerciseDemoHowTo, textAlign: TextAlign.center),
        ),
      ],
    );
  }
}

/// Opens the how-to text for [demo] in a bottom sheet. [withFigure] puts the
/// figure above the text, for a surface that does not draw one itself.
Future<void> showExerciseHowTo(
  BuildContext context,
  ExerciseDemo demo, {
  bool withFigure = false,
}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SheetScaffold(
        title: Text(demo.howTo.title),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (withFigure)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.md),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 176),
                  child: ExerciseDemoFigure(
                    movement: demo.movement,
                    label: demo.howTo.figureLabel,
                  ),
                ),
              ),
            ExerciseHowToText(howTo: demo.howTo),
          ],
        ),
      ),
    );

/// The way to a movement's figure and how-to text from a place that lists or
/// names movements (a picker row, a routine's exercises, the gym session
/// runner). Nothing at all while the gate is off, the bundle is unread, or
/// [name] matches no entry; no figure is drawn until it is pressed.
class ExerciseHowToEntry extends StatelessWidget {
  const ExerciseHowToEntry({super.key, required this.name});

  /// The movement's free-text name.
  final String name;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable:
          Listenable.merge([exerciseDemosGateValue, exerciseDemoBundleValue]),
      builder: (context, _) {
        final demo = exerciseDemoFor(name);
        if (demo == null) return const SizedBox.shrink();
        return IconButton(
          key: const Key('exercise-how-to-entry'),
          tooltip: AppLocalizations.of(context).exerciseDemoHowTo,
          icon: const Icon(Icons.accessibility_new),
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: () => showExerciseHowTo(context, demo, withFigure: true),
        );
      },
    );
  }
}

/// The figure on its 320 x 200 view box, looping over the movement's
/// duration. Under reduced motion (Android's "Remove animations" or iOS
/// "Reduce Motion") it holds the movement's still pose and runs no ticker.
class ExerciseDemoFigure extends StatefulWidget {
  const ExerciseDemoFigure({
    super.key,
    required this.movement,
    required this.label,
  });

  final DemoMovement movement;
  final String label;

  @override
  State<ExerciseDemoFigure> createState() => _ExerciseDemoFigureState();
}

class _ExerciseDemoFigureState extends State<ExerciseDemoFigure>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  AnimationController? _loop;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAccessibilityFeatures() {
    if (mounted) setState(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(ExerciseDemoFigure old) {
    super.didUpdateWidget(old);
    if (old.movement != widget.movement) {
      _loop?.dispose();
      _loop = null;
      _sync();
    }
  }

  void _sync() {
    final loop = _loop ??= AnimationController(
      vsync: this,
      duration: Duration(milliseconds: widget.movement.durationMs),
    );
    syncMotionLoop(context, loop, restValue: widget.movement.stillAt);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _loop?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      image: true,
      label: widget.label,
      excludeSemantics: true,
      child: AspectRatio(
        aspectRatio: demoViewWidth / demoViewHeight,
        child: CustomPaint(
          key: const Key('exercise-demo-figure'),
          painter: ExerciseDemoPainter(
            movement: widget.movement,
            position:
                _loop ?? AlwaysStoppedAnimation(widget.movement.stillAt),
            ink: scheme.onSurface,
            muted: scheme.outline,
            accent: scheme.primary,
            surface: scheme.surface,
          ),
        ),
      ),
    );
  }
}

class ExerciseDemoPainter extends CustomPainter {
  ExerciseDemoPainter({
    required this.movement,
    required this.position,
    required this.ink,
    required this.muted,
    required this.accent,
    required this.surface,
  }) : super(repaint: position);

  final DemoMovement movement;
  final Animation<double> position;
  final Color ink;
  final Color muted;
  final Color accent;
  final Color surface;

  Color _color(DemoTone tone) => switch (tone) {
        DemoTone.ink => ink,
        DemoTone.muted => muted,
        DemoTone.accent => accent,
      };

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    try {
      final drawing =
          demoDrawing(movement, demoPoseAt(movement, position.value));
      final scale = size.width / demoViewWidth < size.height / demoViewHeight
          ? size.width / demoViewWidth
          : size.height / demoViewHeight;
      canvas.translate((size.width - demoViewWidth * scale) / 2,
          (size.height - demoViewHeight * scale) / 2);
      canvas.scale(scale);
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      void strokes(List<DemoStroke> list) {
        for (final s in list) {
          line
            ..color = _color(s.tone)
            ..strokeWidth = s.width;
          canvas.drawLine(
              Offset(s.from.x, s.from.y), Offset(s.to.x, s.to.y), line);
        }
      }

      strokes(drawing.backdrop);
      line
        ..color = muted
        ..strokeWidth = demoBackdropWidth;
      for (final r in drawing.backdropRects) {
        canvas.drawRect(Rect.fromLTWH(r.x, r.y, r.w, r.h), line);
      }
      strokes(drawing.behind);
      strokes(drawing.body);
      final centre = Offset(drawing.headCentre.x, drawing.headCentre.y);
      canvas.drawCircle(centre, drawing.headRadius, Paint()..color = surface);
      line
        ..color = ink
        ..strokeWidth = drawing.headWidth;
      canvas.drawCircle(centre, drawing.headRadius, line);
    } catch (e) {
      debugPrint('exercise demo paint failed: $e');
    } finally {
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(ExerciseDemoPainter old) =>
      old.movement != movement ||
      old.position != position ||
      old.ink != ink ||
      old.muted != muted ||
      old.accent != accent ||
      old.surface != surface;
}

/// The how-to text under its headings. The headings are catalogue strings;
/// the text itself ships in English.
class ExerciseHowToText extends StatelessWidget {
  const ExerciseHowToText({super.key, required this.howTo});

  final ExerciseHowTo howTo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final body = theme.textTheme.bodyLarge;
    List<Widget> section(String heading, String text) => [
          const SizedBox(height: AppSpace.md),
          Semantics(
            header: true,
            child: Text(heading, style: theme.textTheme.titleSmall),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(text, style: body),
        ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!howTo.reviewed)
          Text(
            l10n.exerciseDemoNotReviewed,
            key: const Key('exercise-demo-not-reviewed'),
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ...section(l10n.exerciseDemoSetup, howTo.setup),
        const SizedBox(height: AppSpace.md),
        Semantics(
          header: true,
          child: Text(l10n.exerciseDemoSteps,
              style: theme.textTheme.titleSmall),
        ),
        for (final (i, step) in howTo.steps.indexed)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${i + 1}.', style: body),
                const SizedBox(width: AppSpace.sm),
                Expanded(child: Text(step, style: body)),
              ],
            ),
          ),
        ...section(l10n.exerciseDemoFeel, howTo.feel),
        ...section(l10n.exerciseDemoAvoid, howTo.avoid),
        ...section(l10n.exerciseDemoEasier, howTo.easier),
        ...section(l10n.exerciseDemoSides, howTo.sides),
      ],
    );
  }
}
