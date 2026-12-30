import 'package:flutter/foundation.dart' show setEquals;

import 'pilot_model_contract.dart';

/// Loaded classes and the classes actually checked on this capture are distinct.
class PilotFrameCapabilities {
  const PilotFrameCapabilities(this.mode, this.supported, this.observed);
  final String mode;
  final Set<int> supported, observed;
  static final primary = Set<int>.unmodifiable(PilotModelSpec.primary.classIds);
  static final auxiliary = Set<int>.unmodifiable(
    PilotModelSpec.auxiliary.classIds,
  );
  static const restrictedAuxiliary = <int>{6, 11}; // person, bicycle
  static final both = Set<int>.unmodifiable({...primary, ...auxiliary});
  static final restricted = Set<int>.unmodifiable({
    ...primary,
    ...restrictedAuxiliary,
  });
  static Set<int>? forMode(String? mode) => switch (mode) {
    'dual_trial' => both,
    'dual_restricted' => restricted,
    'primary_only' => primary,
    'recognition_paused' => const <int>{},
    _ => null,
  };
  static bool isDowngrade(String? previous, String? current) {
    final from = forMode(previous), to = forMode(current);
    return from != null && to != null && to.length < from.length;
  }

  static PilotFrameCapabilities? parse(Map<Object?, Object?> raw) {
    final mode = raw['modelMode'];
    final ids = raw['supportedClassIds'], seenIds = raw['observedClassIds'];
    if (mode is! String || ids is! List || seenIds is! List) return null;
    final supported = forMode(mode);
    if (supported == null ||
        ids.any((id) => id is! int) ||
        seenIds.any((id) => id is! int)) {
      return null;
    }
    final actual = ids.cast<int>().toSet(), seen = seenIds.cast<int>().toSet();
    if (actual.length != ids.length ||
        !setEquals(actual, supported) ||
        seen.length != seenIds.length ||
        !supported.containsAll(seen)) {
      return null;
    }
    final valid =
        seen.isEmpty ||
        setEquals(seen, supported) ||
        ((mode == 'dual_trial' || mode == 'dual_restricted') &&
            (setEquals(seen, primary) ||
                setEquals(
                  seen,
                  mode == 'dual_trial' ? auxiliary : restrictedAuxiliary,
                )));
    if (!valid) return null;
    return PilotFrameCapabilities(mode, supported, Set.unmodifiable(seen));
  }
}
