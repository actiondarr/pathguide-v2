import '../menu/menu_reader.dart';
import 'navigation_models.dart';
import 'navigation_facing.dart';

abstract interface class PlaceSearchService {
  MapProvider get provider;
  Future<List<Place>> search(String text);
  Future<Place> resolve(SavedDestination destination);
  Future<void> cancelSearch();
}

abstract interface class WalkingRouteService {
  Future<WalkingRoute> calculate(Coordinate origin, Place destination);
  Future<void> cancelRoute();
}

/// Optional capability: only a provider with actual alternatives implements
/// this. Existing singular services and gate ranking remain compatible.
abstract interface class AlternativeWalkingRouteService {
  Future<List<WalkingRoute>> calculateAlternatives(
    Coordinate origin,
    Place destination,
  );
}

abstract interface class LocationService {
  Future<LocationFix> current();
  Stream<LocationFix> get updates;
  Future<void> start();
  Future<void> stop();
  Future<String?> address(Coordinate coordinate);
  Future<void> keepAwake(bool enabled);
}

/// Ordinary foreground iOS walking navigation only. Request real stationary
/// samples; this changes acquisition, never a route match or direction.
/// Stop, background, timeout, and a later tracking session invalidate the mode.
abstract interface class NavigationRecoveryLocationService {
  Future<void> setRecoveryMode(bool enabled, {bool refresh = false});
}

/// Ordinary Apple stream ownership contract: cancel synchronously detaches
/// the Dart consumer and event handler/owner. A late native cancellation is
/// scoped to the old token and cannot stop or consume the next acquisition.
/// Hardware stop and wake-lock release still require their separate awaits.
/// Non-tokenized providers must not advertise this marker.
abstract interface class NavigationTokenizedAcquisition {}

/// Bounded optical rear-camera observation. Null or stream termination
/// withdraws the sample. It is not a walking direction or a second camera.
abstract interface class NavigationCameraFacingService {
  Stream<CameraFacingReading?> watchCameraFacing(String requestId);
}

/// Shared speech contract; menu's existing native recognizer remains the iOS implementation.
abstract interface class SpeechInputService {
  Future<MenuSpeechResult> listen({
    required bool allowNetwork,
    required void Function(String) onPartial,
    required void Function(MenuSpeechPhase) onPhase,
  });
  Future<void> cancel();
  void dispose();
}

class MenuSpeechInput implements SpeechInputService {
  MenuSpeechInput(this.reader);
  final MenuReader reader;
  @override
  Future<MenuSpeechResult> listen({
    required bool allowNetwork,
    required void Function(String) onPartial,
    required void Function(MenuSpeechPhase) onPhase,
  }) => reader.listen(
    allowNetwork: allowNetwork,
    onPartial: onPartial,
    onPhase: onPhase,
  );
  @override
  Future<void> cancel() => reader.cancel();
  @override
  void dispose() => reader.dispose();
}

class SavedDestination {
  const SavedDestination({
    required this.provider,
    required this.id,
    required this.label,
    required this.savedAt,
    this.applePlace,
  });
  final MapProvider provider;
  final String id, label;
  final DateTime savedAt;
  // Google content is resolved afresh using the place ID, never stored here.
  final Place? applePlace;
  // Display deduplication only. Never used to authorize a mall transfer.
  bool matchesDestination(MapProvider source, String rowId, String? venue) {
    if (provider != source) return false;
    final own = applePlace?.appleVenueId;
    if (source == MapProvider.apple &&
        own != null &&
        own.isNotEmpty &&
        venue != null &&
        venue.isNotEmpty) {
      return own == venue;
    }
    return id == rowId;
  }

  bool matchesPlace(Place p) =>
      matchesDestination(p.provider, p.id, p.appleVenueId);
  bool matchesSaved(SavedDestination p) =>
      matchesDestination(p.provider, p.id, p.applePlace?.appleVenueId);
  factory SavedDestination.fromPlace(Place place, String label) =>
      SavedDestination(
        provider: place.provider,
        id: place.id,
        label: label,
        savedAt: DateTime.now().toUtc(),
        applePlace: place.provider == MapProvider.apple ? place : null,
      );
  factory SavedDestination.fromMap(Map m) => SavedDestination(
    provider: MapProvider.values.byName(m['provider'] as String),
    id: m['id'] as String,
    label: m['label'] as String,
    savedAt: DateTime.parse(m['savedAt'] as String),
    applePlace: m['provider'] == 'apple' && m['place'] != null
        ? Place.fromMap(m['place'] as Map)
        : null,
  );
  Map<String, Object> toMap() => {
    'provider': provider.name,
    'id': id,
    'label': label,
    'savedAt': savedAt.toIso8601String(),
    if (provider == MapProvider.apple && applePlace != null)
      'place': applePlace!.toMap(),
  };
}

abstract interface class DestinationStore {
  Future<({List<SavedDestination> favorites, List<SavedDestination> recent})>
  load();
  Future<void> save(
    List<SavedDestination> favorites,
    List<SavedDestination> recent,
  );
}
