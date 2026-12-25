import 'package:flutter/material.dart';
import 'picking_verification.dart'
    show
        VerificationMissingScans,
        VerificationCountError,
        VerificationController;

Future<bool> showVerificationShortCount(
  BuildContext context, {
  required String productName,
  required num expected,
  required num total,
}) async {
  var answered = false;
  String qty(num value) => value == value.truncateToDouble()
      ? value.toInt().toString()
      : value.toString();
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          icon: const Icon(
            Icons.warning_amber_rounded,
            color: Color(0xffb66a06),
            size: 36,
          ),
          title: const Text('Please check the quantity'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  productName,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 16),
                Text('Your counted total: ${qty(total)} BOX'),
                const SizedBox(height: 16),
                Text(
                  total < expected
                      ? 'This quantity is less than the prepared quantity. Please check the product and count again.'
                      : 'This quantity is more than the prepared quantity. Please check the product and count again.',
                ),
              ],
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () {
                if (answered) return;
                answered = true;
                Navigator.pop(ctx, false);
              },
              child: const Text('Review again'),
            ),
          ],
        ),
      ) ??
      false;
}

Future<void> showVerificationMissingScans(
  BuildContext context,
  VerificationMissingScans error,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (ctx) => AlertDialog(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    icon: const Icon(Icons.qr_code_scanner, color: Color(0xffb3261e), size: 34),
    title: const Text('Products not scanned'),
    content: SizedBox(
      width: 480,
      height: MediaQuery.textScalerOf(ctx)
          .scale(96 + error.products.length * 68.0)
          .clamp(
            120.0,
            (MediaQuery.sizeOf(ctx).height * .45).clamp(120.0, 420.0),
          ),
      child: ListView.separated(
        itemCount: error.products.length + 1,
        separatorBuilder: (_, index) =>
            index == 0 ? const SizedBox(height: 14) : const Divider(),
        itemBuilder: (_, index) {
          if (index == 0) return const Text(VerificationMissingScans.message);
          final product = error.products[index - 1];
          return ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              product.name,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(product.code),
          );
        },
      ),
    ),
    actions: [
      FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xff0874ed),
          foregroundColor: Colors.white,
        ),
        onPressed: () => Navigator.pop(ctx),
        child: const Text('Continue scanning'),
      ),
    ],
  ),
);

Future<void> showVerificationWrongProduct(BuildContext context) {
  var answered = false;
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      icon: const Icon(Icons.error_outline, color: Color(0xffb3261e), size: 36),
      title: const Text('Wrong product'),
      content: const Text(
        "This product is not in this section's order. Please check.",
      ),
      actions: [
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xff0874ed),
            foregroundColor: Colors.white,
          ),
          onPressed: () {
            if (answered) return;
            answered = true;
            Navigator.pop(ctx);
          },
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

Future<void> showVerificationCountError(BuildContext context, String message) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Text(
          message == VerificationController.productNotUploaded
              ? 'Upload needed'
              : 'Check entered quantity',
        ),
        content: Text(message),
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xff0874ed),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );

/// Only the verifier's own saved count is displayed; source quantities stay blind.
class SavedVerificationCountDialog extends StatefulWidget {
  final String productName;
  final String itemCode;
  final num previous;
  final Future<bool> Function(num) onSave;
  const SavedVerificationCountDialog({
    super.key,
    required this.productName,
    required this.itemCode,
    required this.previous,
    required this.onSave,
  });

  @override
  State<SavedVerificationCountDialog> createState() =>
      _SavedVerificationCountDialogState();
}

class _SavedVerificationCountDialogState
    extends State<SavedVerificationCountDialog> {
  late final input = TextEditingController(text: format(widget.previous));
  final focus = FocusNode();
  bool saving = false;
  String error = '';
  String format(num value) => value == value.truncateToDouble()
      ? value.toInt().toString()
      : value.toString();

  Future<void> save() async {
    if (saving) return;
    final qty = num.tryParse(input.text.trim());
    if (qty == null || !qty.isFinite || qty < 0 || qty > 10000000) {
      await showVerificationCountError(
        context,
        VerificationCountError.invalidQuantity,
      );
      return;
    }
    setState(() {
      saving = true;
      error = '';
    });
    var saved = false;
    try {
      saved = await widget.onSave(qty);
      if (mounted && saved) Navigator.pop(context, qty);
    } on VerificationMissingScans catch (e) {
      if (mounted) await showVerificationMissingScans(context, e);
    } on VerificationCountError catch (e) {
      if (mounted) await showVerificationCountError(context, e.message);
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Could not update this count. Please retry.');
      }
    } finally {
      if (mounted && !saved) {
        setState(() => saving = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) focus.requestFocus();
        });
      }
    }
  }

  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      icon: const Icon(
        Icons.info_outline_rounded,
        color: Color(0xff0874ed),
        size: 36,
      ),
      title: const Text('Already scanned'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.productName,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(widget.itemCode),
              const SizedBox(height: 18),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xffeaf5ff),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  'Previously scanned: ${format(widget.previous)} BOX',
                  style: const TextStyle(
                    color: Color(0xff0759ac),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Check the total quantity. Update replaces your previous count.',
              ),
              const SizedBox(height: 18),
              TextField(
                key: const ValueKey('verification-duplicate-qty'),
                controller: input,
                focusNode: focus,
                autofocus: true,
                enabled: !saving,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onSubmitted: (_) => save(),
                decoration: InputDecoration(
                  labelText: 'Total quantity',
                  suffixText: 'BOX',
                  border: const OutlineInputBorder(),
                  errorText: error.isEmpty ? null : error,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: saving ? null : save,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xff0874ed),
            foregroundColor: Colors.white,
          ),
          icon: Icon(saving ? Icons.hourglass_top : Icons.check),
          label: const Text('Update'),
        ),
      ],
    ),
  );
}

const workspaceNavy = Color(0xff071d3b);
const workspaceMuted = Color(0xff53677e);
const workspaceTeal = Color(0xff008b95);

/// Static vector surfaces: no network assets, blur layers or repeating animation.
class WorkspaceBackdrop extends StatelessWidget {
  final Widget child;
  const WorkspaceBackdrop({super.key, required this.child});
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xfffbfdff), Color(0xffedf8ff)],
      ),
    ),
    child: CustomPaint(
      painter: const _Waves(),
      child: SizedBox.expand(child: child),
    ),
  );
}

class WorkspaceEntrance extends StatelessWidget {
  final Widget child;
  const WorkspaceEntrance({super.key, required this.child});
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260),
    curve: Curves.easeOutCubic,
    builder: (_, value, child) => Opacity(
      opacity: value,
      child: Transform.translate(
        offset: Offset(0, 10 * (1 - value)),
        child: child,
      ),
    ),
    child: child,
  );
}

class WorkspaceIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  const WorkspaceIcon(
    this.icon, {
    super.key,
    this.color = workspaceTeal,
    this.size = 72,
  });
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(size * .28),
      border: Border.all(color: Colors.white, width: 1.5),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Colors.white, Color.lerp(Colors.white, color, .20)!],
      ),
      boxShadow: [
        BoxShadow(
          color: color.withValues(alpha: .16),
          blurRadius: 18,
          offset: const Offset(0, 8),
        ),
      ],
    ),
    child: Icon(icon, size: size * .48, color: color),
  );
}

class WorkspacePrimaryButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  const WorkspacePrimaryButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
  });
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(28),
      boxShadow: onPressed == null
          ? []
          : [
              const BoxShadow(
                color: Color(0x25008b95),
                blurRadius: 18,
                offset: Offset(0, 7),
              ),
            ],
    ),
    child: FilledButton.icon(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: workspaceTeal,
        foregroundColor: Colors.white,
        disabledBackgroundColor: const Color(0xffdce7ed),
        disabledForegroundColor: const Color(0xff738291),
        minimumSize: const Size(double.infinity, 56),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      icon: Icon(icon, size: 23),
      label: Text(label, textAlign: TextAlign.center),
    ),
  );
}

class PharmacyBanner extends StatelessWidget {
  final double height;
  const PharmacyBanner({super.key, this.height = 130});
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      height: height,
      width: double.infinity,
      child: RepaintBoundary(
        child: CustomPaint(painter: const _PharmacyScene()),
      ),
    ),
  );
}

class WorkspaceWavePanel extends StatelessWidget {
  final Widget child;
  final Color color;
  final EdgeInsets padding;
  final bool dark;
  const WorkspaceWavePanel({
    super.key,
    required this.child,
    this.color = workspaceTeal,
    this.padding = const EdgeInsets.all(22),
    this.dark = false,
  });
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(26),
      boxShadow: [
        BoxShadow(
          color: color.withValues(alpha: .16),
          blurRadius: 22,
          offset: const Offset(0, 9),
        ),
      ],
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.white, width: 1.5),
          borderRadius: BorderRadius.circular(26),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? [const Color(0xff20a7b0), const Color(0xff007887)]
                : [Colors.white, Color.lerp(Colors.white, color, .16)!],
          ),
        ),
        child: CustomPaint(
          painter: _Waves(accent: dark ? Colors.white : color, panel: true),
          child: Padding(padding: padding, child: child),
        ),
      ),
    ),
  );
}

class _Waves extends CustomPainter {
  final Color accent;
  final bool panel;
  const _Waves({this.accent = const Color(0xff41c5db), this.panel = false});
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    for (var i = 0; i < 2; i++) {
      final path = Path()
        ..moveTo(w * (panel ? .4 : -.2), h)
        ..cubicTo(
          w * .6,
          h - (panel ? 22 : 85) - i * 25,
          w * .8,
          h - (panel ? 18 : 15) - i * 50,
          w,
          h - (panel ? 50 : 90) + i * 25,
        )
        ..lineTo(w, h)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..color = accent.withValues(
            alpha: panel ? .10 + i * .08 : .08 + i * .03,
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_Waves old) => old.accent != accent || old.panel != panel;
}

class _PharmacyScene extends CustomPainter {
  const _PharmacyScene();
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xffe9f8ff), Color(0xffc8edf1)],
        ).createShader(rect),
    );
    // Soft pharmacy shelves recede behind the foreground bottles.
    final shelf = Paint()
      ..color = const Color(0xffa7d3dc).withValues(alpha: .22);
    for (var y = 0; y < 3; y++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * .36, y * 32, w * .6, 3),
          const Radius.circular(2),
        ),
        shelf,
      );
      for (var x = 0; x < 7; x++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * .39 + x * w * .08, y * 32 + 7, w * .035, 22),
            const Radius.circular(3),
          ),
          shelf,
        );
      }
    }
    void bottle(double x, double y, double width, double height, Color color) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y + 9, width, height - 9),
          const Radius.circular(9),
        ),
        Paint()..color = color,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x + 4, y, width - 8, 12),
          const Radius.circular(3),
        ),
        Paint()..color = Colors.white,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x + 3, y + height * .43, width - 6, height * .32),
          const Radius.circular(2),
        ),
        Paint()..color = Colors.white.withValues(alpha: .86),
      );
      canvas.drawRect(
        Rect.fromLTWH(x + 9, y + height * .52, width - 18, 3),
        Paint()..color = const Color(0xff62c0cc),
      );
    }

    bottle(w * .67, h * .19, 40, h * .64, const Color(0xff75c6cf));
    bottle(w * .58, h * .43, 30, h * .44, const Color(0xffd8eff4));
    final bowl = Path()
      ..moveTo(w * .79, h * .54)
      ..lineTo(w * .97, h * .54)
      ..quadraticBezierTo(w * .97, h * .88, w * .88, h * .88)
      ..quadraticBezierTo(w * .79, h * .88, w * .79, h * .54);
    canvas.drawPath(bowl, Paint()..color = Colors.white.withValues(alpha: .92));
    canvas.drawLine(
      Offset(w * .85, h * .70),
      Offset(w * .91, h * .70),
      Paint()
        ..color = workspaceTeal
        ..strokeWidth = 5,
    );
    canvas.drawLine(
      Offset(w * .88, h * .62),
      Offset(w * .88, h * .78),
      Paint()
        ..color = workspaceTeal
        ..strokeWidth = 5,
    );
    final fade = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xfff8fcff), Color(0x00f8fcff)],
      ).createShader(rect);
    canvas.drawRect(rect, fade);
    final wave = Path()
      ..moveTo(0, h * .65)
      ..cubicTo(w * .28, h * .45, w * .49, h * 1.2, w, h * .85)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(wave, Paint()..color = const Color(0xfff5fbff));
    canvas.drawPath(
      Path()
        ..moveTo(0, h * .65)
        ..cubicTo(w * .28, h * .45, w * .49, h * 1.2, w, h * .85),
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_PharmacyScene old) => false;
}
