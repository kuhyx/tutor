/// The parts of a web address as Python's `urlsplit` cuts them.
library;

final _scheme = RegExp('^([A-Za-z][A-Za-z0-9+.-]*):');
final _start = RegExp('^[\u0000-\u0020]+');
final _dropped = RegExp('[\t\r\n]');

/// An address cut in parts. It takes any text: unlike [Uri] it changes
/// nothing, as an address is compared and stored as it was written.
class WebAddress {
  const new _(this.scheme, this.place, this.path, this.query);

  /// The parts of [text].
  factory of(String text) {
    var rest = text.replaceFirst(_start, '').replaceAll(_dropped, '');
    var scheme = '';
    if (_scheme.firstMatch(rest) case final found?) {
      scheme = found[1]!.toLowerCase();
      rest = rest.substring(found.end);
    }
    var place = '';
    if (rest.startsWith('//')) {
      final end = rest.indexOf(RegExp('[/?#]'), 2);
      place = rest.substring(2, end < 0 ? null : end);
      rest = end < 0 ? '' : rest.substring(end);
    }
    rest = rest.split('#').first;
    final asked = rest.indexOf('?');
    return WebAddress._(
      scheme,
      place,
      asked < 0 ? rest : rest.substring(0, asked),
      asked < 0 ? '' : rest.substring(asked + 1),
    );
  }

  /// `https`, in lower case; empty without one.
  final String scheme;

  /// User, host and port (`netloc`).
  final String place;

  /// What follows the host.
  final String path;

  /// What follows the `?`.
  final String query;

  /// The host in lower case; null without one.
  String? get host {
    final whole = place.substring(place.lastIndexOf('@') + 1);
    final bracket = whole.indexOf('[');
    final name = bracket < 0
        ? whole.split(':').first
        : whole.substring(bracket + 1).split(']').first;
    return name.isEmpty ? null : name.toLowerCase();
  }
}
