import 'dart:async';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:follow/core/cache/disk_cache.dart';

/// Artwork cache whose size is governed by [DiskCache].
///
/// The stock manager keeps 200 images no matter how large they are, so a big
/// library kept downloading its covers again. It shares the stock folder and
/// index, which keeps artwork cached by earlier versions.
class CoverCacheManager extends CacheManager with ImageCacheManager {
  CoverCacheManager(this._disk)
    : super(
        Config(
          DefaultCacheManager.key,
          stalePeriod: const Duration(days: 365),
          maxNrOfCacheObjects: 5000,
          fileService: TimeoutFileService(HttpFileService()),
        ),
      );

  final DiskCache _disk;

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) => super
      .getFileStream(
        url,
        key: key,
        headers: headers,
        withProgress: withProgress,
      )
      .map((response) {
        if (response is FileInfo) {
          if (response.source == FileSource.Cache) {
            unawaited(_disk.touch(response.file));
          } else {
            _disk.scheduleTrim();
          }
        }
        return response;
      });
}

/// Gives up on stalled image requests. Only a few run at a time and the plain
/// client waits forever, so on a bad connection a handful of dead requests
/// would keep every other cover from loading.
class TimeoutFileService extends FileService {
  TimeoutFileService(this._inner, {this.timeout = const Duration(seconds: 20)});

  final FileService _inner;
  final Duration timeout;

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async => _TimeoutResponse(
    await _inner.get(url, headers: headers).timeout(timeout),
    timeout,
  );
}

class _TimeoutResponse implements FileServiceResponse {
  _TimeoutResponse(this._inner, this._timeout);

  final FileServiceResponse _inner;
  final Duration _timeout;

  @override
  Stream<List<int>> get content => _inner.content.timeout(_timeout);

  @override
  int? get contentLength => _inner.contentLength;

  @override
  int get statusCode => _inner.statusCode;

  @override
  DateTime get validTill => _inner.validTill;

  @override
  String? get eTag => _inner.eTag;

  @override
  String get fileExtension => _inner.fileExtension;
}
