import 'package:flutter/material.dart';

/// One primary action below a separately scrolling route review. The caller
/// owns every readiness/validation decision; this widget cannot start a trip.
/// No fixed bar height: the label may wrap when accessibility text is enlarged.
class GuideStartAction extends StatelessWidget {
  const GuideStartAction({
    super.key,
    required this.onPressed,
    required this.label,
  });

  final VoidCallback? onPressed;
  final Widget label;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
    child: SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
        child: label,
      ),
    ),
  );
}
