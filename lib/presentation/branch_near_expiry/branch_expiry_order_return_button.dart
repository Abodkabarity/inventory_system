import 'package:flutter/material.dart';

/// Matches the branch workspace's animated Go to Order Page control.
class BranchExpiryOrderReturnButton extends StatefulWidget {
  final VoidCallback onPressed;
  const BranchExpiryOrderReturnButton({super.key, required this.onPressed});

  @override
  State<BranchExpiryOrderReturnButton> createState() =>
      _BranchExpiryOrderReturnButtonState();
}

class _BranchExpiryOrderReturnButtonState
    extends State<BranchExpiryOrderReturnButton>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse.stop();
      _pulse.value = 0;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _pulse,
    builder: (_, child) => Transform.scale(
      scale: 1 + _pulse.value * .035,
      alignment: Alignment.centerLeft,
      child: child,
    ),
    child: Tooltip(
      message: 'Back to Daily Order',
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFF59E0B).withValues(alpha: .34),
              blurRadius: 26,
              offset: const Offset(0, 9),
            ),
          ],
        ),
        child: FilledButton.icon(
          onPressed: widget.onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF2563EB),
            foregroundColor: Colors.white,
            side: const BorderSide(color: Color(0xFFF59E0B), width: 1.4),
            shape: const StadiumBorder(),
            padding: const EdgeInsets.fromLTRB(8, 9, 14, 9),
          ),
          icon: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .20),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.keyboard_double_arrow_left_rounded,
              size: 24,
            ),
          ),
          label: const Text(
            'Go to Order Page',
            style: TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 13.5,
              letterSpacing: .1,
            ),
          ),
        ),
      ),
    ),
  );
}
