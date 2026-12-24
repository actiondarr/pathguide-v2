import 'navigation_models.dart';

/// Parse only explicit destination data. Never open/resolve URLs or infer a
/// destination from a map viewport, tracking metadata or a route's origin.
sealed class DestinationInput {
  const DestinationInput();

  static DestinationInput parse(String input) {
    final value = input.trim();
    if (value.isEmpty) return const DestinationQuery('');
    if (value.length > 4096 || RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
      return const DestinationRejected(DestinationInputIssue.invalid);
    }
    final isLink =
        RegExp(r'^[a-z][a-z0-9+.-]*:', caseSensitive: false).hasMatch(value) ||
        RegExp(
          r'^(?:maps\.apple\.com|maps\.google\.com(?:\.hk)?|maps\.app\.goo\.gl|goo\.gl/maps|(?:www\.)?google\.com(?:\.hk)?/maps)(?:[/?#]|$)',
          caseSensitive: false,
        ).hasMatch(value);
    if (!isLink) {
      if (RegExp(
        r'://|maps\.app\.goo\.gl|goo\.gl/maps',
        caseSensitive: false,
      ).hasMatch(value)) {
        return const DestinationRejected(DestinationInputIssue.unsupportedLink);
      }
      return _query(value);
    }
    try {
      final uri = Uri.parse(value.contains('://') ? value : 'https://$value');
      if (!const {'https', 'http'}.contains(uri.scheme.toLowerCase()) ||
          uri.userInfo.isNotEmpty ||
          uri.hasPort && uri.port != (uri.scheme == 'https' ? 443 : 80)) {
        return const DestinationRejected(DestinationInputIssue.unsupportedLink);
      }
      final host = uri.host.toLowerCase();
      if (host == 'maps.app.goo.gl' ||
          host == 'goo.gl' ||
          host == 'maps.apple.com' &&
              uri.pathSegments.firstOrNull == 'shorten') {
        return const DestinationRejected(DestinationInputIssue.shortLink);
      }
      final parts = uri.pathSegments;
      String? field(String name) {
        final values = uri.queryParametersAll[name];
        if (values == null) return null;
        if (values.length != 1) throw const FormatException('Ambiguous link');
        return values.single.trim().isEmpty ? null : values.single.trim();
      }

      if (host == 'maps.apple.com') {
        final destination =
            field('daddr') ?? field('address') ?? field('q') ?? field('query');
        if (destination != null) return _query(destination);
        // A supplied coordinate is never a verified shop or entrance.
        final coordinate = field('coordinate') ?? field('ll');
        if (coordinate != null) return _coordinate(coordinate);
        return const DestinationRejected(DestinationInputIssue.unsupportedLink);
      }
      if (const {
            'www.google.com',
            'google.com',
            'maps.google.com',
            'www.google.com.hk',
            'google.com.hk',
            'maps.google.com.hk',
          }.contains(host) &&
          (host.startsWith('maps.google.com') || parts.firstOrNull == 'maps')) {
        final path = parts.firstOrNull == 'maps'
            ? parts.skip(1).toList()
            : parts;
        final kind = path.firstOrNull;
        if (kind == 'dir') {
          final explicit = field('destination');
          final legacy = field('daddr');
          if (explicit != null && legacy != null && explicit != legacy) {
            return const DestinationRejected(DestinationInputIssue.invalid);
          }
          final destination = explicit ?? legacy;
          if (destination != null) return _query(destination);
          // Google direction paths may contain multiple stops. The last
          // actual stop, not the second segment, is the destination. Only
          // known trailing map metadata can follow the stop list.
          final stops = path.skip(1).toList();
          while (stops.isNotEmpty &&
              (stops.last.isEmpty ||
                  stops.last.startsWith('@') ||
                  stops.last.startsWith('data='))) {
            stops.removeLast();
          }
          if (stops.length >= 2 &&
              stops.last.isNotEmpty &&
              stops
                  .skip(1)
                  .every(
                    (stop) =>
                        stop.isNotEmpty &&
                        !stop.startsWith('@') &&
                        !stop.startsWith('data='),
                  )) {
            if (stops.first.startsWith('@') ||
                stops.first.startsWith('data=')) {
              return const DestinationRejected(DestinationInputIssue.invalid);
            }
            return _query(stops.last.replaceAll('+', ' '));
          }
          return const DestinationRejected(
            DestinationInputIssue.unsupportedLink,
          );
        }
        final query = field('query') ?? field('q') ?? field('daddr');
        if (query != null) return _query(query);
        if ((kind == 'place' || kind == 'search') &&
            path.length >= 2 &&
            !path[1].startsWith('@') &&
            !path[1].startsWith('data=')) {
          return _query(path[1].replaceAll('+', ' '));
        }
      }
      return const DestinationRejected(DestinationInputIssue.unsupportedLink);
    } on FormatException {
      return const DestinationRejected(DestinationInputIssue.invalid);
    }
  }

  static final _pair = RegExp(
    r'^([+-]?(?:\d+(?:\.\d+)?|\.\d+))\s*,\s*([+-]?(?:\d+(?:\.\d+)?|\.\d+))$',
  );

  static DestinationInput _query(String text) {
    final query = text.trim();
    if (query.isEmpty ||
        query.length > 200 ||
        RegExp(r'[\x00-\x1f\x7f]|://').hasMatch(query)) {
      return const DestinationRejected(DestinationInputIssue.invalid);
    }
    if (_pair.hasMatch(query)) return _coordinate(query);
    return DestinationQuery(query);
  }

  static DestinationInput _coordinate(String raw) {
    final match = _pair.firstMatch(raw.trim());
    if (match == null) {
      return const DestinationRejected(DestinationInputIssue.invalid);
    }
    final point = Coordinate(double.parse(match[1]!), double.parse(match[2]!));
    if (!point.valid) {
      return const DestinationRejected(DestinationInputIssue.invalid);
    }
    // This is the Hong Kong pilot, not a worldwide navigation service.
    if (point.latitude < 22 ||
        point.latitude > 22.65 ||
        point.longitude < 113.8 ||
        point.longitude > 114.6) {
      return const DestinationRejected(DestinationInputIssue.outsidePilot);
    }
    return DestinationCoordinate(point);
  }
}

class DestinationQuery extends DestinationInput {
  const DestinationQuery(this.text);
  final String text;
}

class DestinationCoordinate extends DestinationInput {
  const DestinationCoordinate(this.coordinate);
  final Coordinate coordinate;
}

enum DestinationInputIssue { invalid, unsupportedLink, shortLink, outsidePilot }

class DestinationRejected extends DestinationInput {
  const DestinationRejected(this.issue);
  final DestinationInputIssue issue;
}
