class LyricLine {
  final Duration timestamp;
  final String text;

  const LyricLine({required this.timestamp, required this.text});

  static List<LyricLine> parseLrc(String rawLrc) {
    final regex = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\](.*)');
    final List<LyricLine> lines = [];

    for (final rawLine in rawLrc.split('\n')) {
      final match = regex.firstMatch(rawLine.trim());
      if (match != null) {
        final mins = int.tryParse(match.group(1) ?? '0') ?? 0;
        final secs = int.tryParse(match.group(2) ?? '0') ?? 0;
        final fracStr = match.group(3) ?? '0';
        final millis = fracStr.length == 2
            ? (int.tryParse(fracStr) ?? 0) * 10
            : (int.tryParse(fracStr.padRight(3, '0').substring(0, 3)) ?? 0);
        final text = (match.group(4) ?? '').trim();
        if (text.isNotEmpty) {
          lines.add(
            LyricLine(
              timestamp: Duration(
                minutes: mins,
                seconds: secs,
                milliseconds: millis,
              ),
              text: text,
            ),
          );
        }
      }
    }

    lines.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return lines;
  }
}
