import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/network/media_url.dart';
import 'package:follow/data/models/lyric_line.dart';
import 'package:follow/data/services/api/api_client.dart';

class LyricsFormatException implements Exception {
  final String message;

  const LyricsFormatException(this.message);

  @override
  String toString() => 'LyricsFormatException: $message';
}

class LyricsService {
  static const int maxCacheEntries = 50;

  static final RegExp _leadingTimestampPattern = RegExp(
    r'^\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]',
  );
  static final RegExp _offsetTagPattern = RegExp(
    r'^\[offset:\s*([+-]?\d+)\s*\]$',
    caseSensitive: false,
  );
  static final RegExp _inlineTimestampPattern = RegExp(
    r'<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>',
  );

  final Dio? _overrideDio;
  final LinkedHashMap<String, LyricsPayload> _memoryCache =
      LinkedHashMap<String, LyricsPayload>();

  LyricsService({Dio? dio}) : _overrideDio = dio;

  String _cacheKey(String trackId) {
    final baseUrl = _overrideDio?.options.baseUrl;
    final scope = (baseUrl != null && baseUrl.isNotEmpty)
        ? baseUrl
        : AppConfig.apiBaseUrl;
    return '$scope|$trackId';
  }

  LyricsPayload? _readFromCache(String key) {
    final existing = _memoryCache.remove(key);
    if (existing != null) {
      _memoryCache[key] = existing;
    }
    return existing;
  }

  void _writeToCache(String key, LyricsPayload payload) {
    _memoryCache.remove(key);
    _memoryCache[key] = payload;
    while (_memoryCache.length > maxCacheEntries) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
  }

  void clearCache() {
    _memoryCache.clear();
  }

  Future<LyricsPayload> fetchPayload(
    String trackId, {
    bool forceRefresh = false,
  }) async {
    final key = _cacheKey(trackId);
    if (!forceRefresh) {
      final cached = _readFromCache(key);
      if (cached != null) return cached;
    }

    final url = resolveTrackLyricsUri(trackId).toString();
    try {
      final response = await (_overrideDio ?? ApiClient.instance).get(url);
      final format = response.headers.value('x-follow-lyrics-format');
      final payload = LyricsPayload(
        format == 'instrumental'
            ? format
            : (response.statusCode == 204 ? 'none' : format),
        response.data?.toString() ?? '',
      );
      _writeToCache(key, payload);
      return payload;
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) {
        const emptyPayload = LyricsPayload('none', '');
        _writeToCache(key, emptyPayload);
        return emptyPayload;
      }
      rethrow;
    }
  }

  Future<List<LyricLine>> fetchLyrics(String trackId) async =>
      parsePayload(await fetchPayload(trackId));

  List<LyricLine> parsePayload(LyricsPayload payload) {
    final format = payload.format;
    if (format == 'instrumental') {
      return const [
        LyricLine(timestamp: Duration.zero, text: '', instrumental: true),
      ];
    }
    if (format == 'none') return [];
    final content = payload.text;
    if (format == 'plain') {
      if (content.trim().isEmpty) return [];
      return [
        LyricLine(timestamp: Duration.zero, text: content, plainText: true),
      ];
    }
    final lyrics = parseLrc(content);
    if (lyrics.isNotEmpty) {
      return lyrics;
    }
    if (format == null) {
      if (content.trim().isNotEmpty) {
        return [
          LyricLine(timestamp: Duration.zero, text: content, plainText: true),
        ];
      }
      return [];
    }
    throw const LyricsFormatException('未找到带时间戳的歌词');
  }

  List<LyricLine> parseLrc(String lrcContent) {
    final rawLines = lrcContent.split(RegExp(r'\r?\n'));
    var offsetMs = 0;

    for (final rawLine in rawLines) {
      final offsetMatch = _offsetTagPattern.firstMatch(rawLine.trim());
      if (offsetMatch != null) {
        offsetMs = int.tryParse(offsetMatch.group(1)!) ?? 0;
      }
    }

    final offsetDuration = Duration(milliseconds: offsetMs);
    final lines = <LyricLine>[];

    for (final rawLine in rawLines) {
      final trimmedLine = rawLine.trimLeft();
      final timestamps = <Duration>[];
      var remaining = trimmedLine;

      while (true) {
        final match = _leadingTimestampPattern.firstMatch(remaining);
        if (match == null) break;
        timestamps.add(_applyOffset(_parseTimestamp(match), offsetDuration));
        remaining = remaining.substring(match.end);
      }

      if (timestamps.isEmpty) continue;

      final parsedText = _parseLyricText(
        remaining.trim(),
        offsetDuration: offsetDuration,
      );

      if (parsedText.text.isEmpty) continue;

      for (final timestamp in timestamps) {
        lines.add(
          LyricLine(
            timestamp: timestamp,
            text: parsedText.text,
            segments: timestamps.length == 1 ? parsedText.segments : const [],
          ),
        );
      }
    }

    // Sort by timestamp while preserving source order for equal timestamps.
    final indexedLines = lines.asMap().entries.toList()
      ..sort((a, b) {
        final timestampComparison = a.value.timestamp.compareTo(
          b.value.timestamp,
        );
        return timestampComparison != 0
            ? timestampComparison
            : a.key.compareTo(b.key);
      });
    return indexedLines.map((entry) => entry.value).toList();
  }

  Duration _applyOffset(Duration timestamp, Duration offset) {
    final adjusted = timestamp - offset;
    return adjusted.isNegative ? Duration.zero : adjusted;
  }

  Duration _parseTimestamp(Match match) {
    final minutes = int.parse(match.group(1)!);
    final seconds = int.parse(match.group(2)!);
    final frac = match.group(3);
    final milliseconds = frac == null ? 0 : int.parse(frac.padRight(3, '0'));
    return Duration(
      minutes: minutes,
      seconds: seconds,
      milliseconds: milliseconds,
    );
  }

  _ParsedLyricText _parseLyricText(
    String source, {
    required Duration offsetDuration,
  }) {
    final matches = _inlineTimestampPattern.allMatches(source).toList();
    if (matches.isEmpty) {
      return _ParsedLyricText(source, const []);
    }

    final cleanText = source.replaceAll(_inlineTimestampPattern, '').trim();
    if (source.substring(0, matches.first.start).trim().isNotEmpty) {
      return _ParsedLyricText(cleanText, const []);
    }

    final segments = <LyricSegment>[];
    Duration? previousTimestamp;
    for (var index = 0; index < matches.length; index++) {
      final match = matches[index];
      final timestamp = _applyOffset(_parseTimestamp(match), offsetDuration);
      final textEnd = index + 1 < matches.length
          ? matches[index + 1].start
          : source.length;
      final text = source.substring(match.end, textEnd);

      if (text.trim().isEmpty ||
          previousTimestamp != null && timestamp < previousTimestamp) {
        return _ParsedLyricText(cleanText, const []);
      }

      segments.add(LyricSegment(timestamp: timestamp, text: text));
      previousTimestamp = timestamp;
    }

    return _ParsedLyricText(cleanText, List.unmodifiable(segments));
  }
}

class _ParsedLyricText {
  const _ParsedLyricText(this.text, this.segments);

  final String text;
  final List<LyricSegment> segments;
}

class LyricsPayload {
  const LyricsPayload(this.format, this.text);

  final String? format;
  final String text;

  Map<String, dynamic> toJson() => {'format': format, 'text': text};

  factory LyricsPayload.fromJson(Map<String, dynamic> json) =>
      LyricsPayload(json['format'] as String?, json['text'] as String);
}
