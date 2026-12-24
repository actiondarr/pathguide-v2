import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/destination_input.dart';

void main() {
  test('Google direction path selects last explicit stop not a waypoint', () {
    for (final input in [
      'https://www.google.com/maps/dir/Origin/Waypoint/Final',
      'https://www.google.com/maps/dir/Origin/Waypoint/Final/@22.3,114.2,17z/data=ABC/',
      'https://www.google.com/maps/dir//Waypoint/Final',
    ]) {
      expect((DestinationInput.parse(input) as DestinationQuery).text, 'Final');
    }
  });
  test(
    'ambiguous stops and contradictory explicit destinations are rejected',
    () {
      for (final input in [
        'https://www.google.com/maps/dir/Origin/@22.3,114.2,17z/Final',
        'https://www.google.com/maps/dir/Origin//Final',
        'https://www.google.com/maps/dir/Origin/Waypoint?destination=Final&daddr=Other',
      ]) {
        expect(DestinationInput.parse(input), isA<DestinationRejected>());
      }
    },
  );
}
