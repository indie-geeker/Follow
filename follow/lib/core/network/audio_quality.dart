enum AudioQuality {
  original(null),
  high(256),
  medium(192),
  low(128);

  const AudioQuality(this.bitrate);

  final int? bitrate;

  static AudioQuality parse(String? value) => values.firstWhere(
    (quality) => quality.name == value,
    orElse: () => AudioQuality.original,
  );
}
