import 'package:geocoding/geocoding.dart';

/// "City, Country" from reverse-geocoding results.
///
/// iOS often returns an empty string (not null) for locality in Nepal, so
/// `locality ?? subAdministrativeArea` gave "" and only "Nepal" was shown.
/// This looks through every placemark and every place field for the first
/// real name.
String placeLabel(List<Placemark> marks) {
  if (marks.isEmpty) return '';
  String clean(String? v) => (v ?? '').trim();
  final country = marks.map((m) => clean(m.country)).firstWhere((c) => c.isNotEmpty, orElse: () => '');

  bool usable(String v) =>
      v.isNotEmpty &&
      v.toLowerCase() != country.toLowerCase() &&
      !RegExp(r'^\d').hasMatch(v) && // house numbers
      !RegExp(r'^[A-Z0-9]{4}\+[A-Z0-9]{2,}').hasMatch(v); // plus codes

  String pick(String? Function(Placemark) f) {
    for (final m in marks) {
      final v = clean(f(m));
      if (usable(v)) return v;
    }
    return '';
  }

  var city = pick((m) => m.locality);
  if (city.isEmpty) city = pick((m) => m.subAdministrativeArea);
  if (city.isEmpty) city = pick((m) => m.subLocality);
  if (city.isEmpty) city = pick((m) => m.administrativeArea);
  if (city.isEmpty) city = pick((m) => m.name);
  return [city, country].where((s) => s.isNotEmpty).join(', ');
}
