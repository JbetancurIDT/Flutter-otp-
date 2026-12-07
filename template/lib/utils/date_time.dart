DateTime parseUtcIso8601(String value) {
  final hasTimezone = RegExp(r'(?:[zZ]|[+-]\d{2}:?\d{2})$').hasMatch(value);
  return DateTime.parse(hasTimezone ? value : '${value}Z').toUtc();
}
