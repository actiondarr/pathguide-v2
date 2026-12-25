import 'package:flutter/foundation.dart' show setEquals;

import 'pilot_model_contract.dart';

/// Strict native pilot capability metadata. Never trust arbitrary IDs or
/// confuse loaded categories with the fresh groups actually observed.
class PilotFrameCapabilities {
  const PilotFrameCapabilities(this.mode, this.supported, this.observed);
  final String mode;
  final Set<int> supported, observed;
  static const mixed10 = <int>{6, 11, 7, 8, 9, 24, 1, 49, 26, 18};
  static final primary = PilotModelSpec.primary.classIds.toSet();
  static final auxiliary = PilotModelSpec.auxiliary.classIds.toSet();
  static final both = {...primary, ...auxiliary};

  static PilotFrameCapabilities? parse(Map<Object?, Object?> raw) {
    final mode = raw['modelMode'];
    final ids = raw['supportedClassIds'];
    if (mode is! String ||
        !['dual_trial', 'mixed10_fallback'].contains(mode) ||
        ids is! List ||
        ids.any((id) => id is! int)) {
      return null;
    }
    final expected = mode == 'dual_trial' ? both : mixed10;
    final actual = ids.cast<int>().toSet();
    if (actual.length != ids.length || !setEquals(actual, expected)) {
      return null;
    }
    final observed = raw['observedClassIds'];
    if (observed is! List ||
        observed.any((id) => id is! int || !expected.contains(id)) ||
        observed.toSet().length != observed.length) {
      return null;
    }
    final seen = observed.cast<int>().toSet();
    if (mode == 'dual_trial' &&
        !(seen.isEmpty ||
            setEquals(seen, primary) ||
            setEquals(seen, auxiliary) ||
            setEquals(seen, both))) {
      return null;
    }
    if (mode == 'mixed10_fallback' &&
        seen.isNotEmpty &&
        !setEquals(seen, mixed10)) {
      return null;
    }
    return PilotFrameCapabilities(
      mode,
      Set.unmodifiable(actual),
      Set.unmodifiable(seen),
    );
  }
}
