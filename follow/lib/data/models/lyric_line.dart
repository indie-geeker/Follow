class LyricSegment {
  final Duration timestamp;
  final String text;

  const LyricSegment({required this.timestamp, required this.text});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricSegment &&
          timestamp == other.timestamp &&
          text == other.text;

  @override
  int get hashCode => Object.hash(timestamp, text);
}

class LyricLine {
  final Duration timestamp;
  final String text;
  final List<LyricSegment> segments;
  final bool plainText;
  final bool instrumental;

  const LyricLine({
    required this.timestamp,
    required this.text,
    this.segments = const [],
    this.plainText = false,
    this.instrumental = false,
  });

  @override
  String toString() => 'LyricLine(${timestamp.inSeconds}s: $text)';
}
