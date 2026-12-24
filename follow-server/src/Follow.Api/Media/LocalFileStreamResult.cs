using Follow.Core.Services;
using Follow.Infrastructure.Storage;

namespace Follow.Api.Media;

/// <summary>
/// Streams a validated local file directly to the HTTP response with single-range
/// 200/206/416 and ETag 304 semantics (used for direct-read library files and transcoded caches).
/// </summary>
public sealed class LocalFileStreamResult : IResult
{
    private readonly string _fullPath;
    private readonly string _contentType;
    private readonly string? _etag;
    private readonly string _cacheControl;
    private readonly IReadOnlyDictionary<string, string>? _extraHeaders;

    public LocalFileStreamResult(
        string fullPath,
        string contentType,
        string? etag = null,
        string? cacheControl = null,
        IReadOnlyDictionary<string, string>? extraHeaders = null)
    {
        _fullPath = fullPath;
        _contentType = contentType;
        _etag = etag;
        _cacheControl = string.IsNullOrWhiteSpace(cacheControl)
            ? StorageObjectResult.DefaultCacheControl
            : cacheControl;
        _extraHeaders = extraHeaders;
    }

    public async Task ExecuteAsync(HttpContext httpContext)
    {
        var cancellationToken = httpContext.RequestAborted;
        var fileInfo = new FileInfo(_fullPath);
        if (!fileInfo.Exists || MusicImportPathPolicy.IsReparsePoint(fileInfo))
        {
            httpContext.Response.StatusCode = StatusCodes.Status404NotFound;
            return;
        }

        var isHead = HttpMethods.IsHead(httpContext.Request.Method);
        FileStream? stream = null;
        try
        {
            long fileLength;
            if (!isHead)
            {
                try
                {
                    stream = new FileStream(
                        _fullPath,
                        FileMode.Open,
                        FileAccess.Read,
                        FileShare.Read | FileShare.Delete,
                        64 * 1024,
                        FileOptions.Asynchronous | FileOptions.SequentialScan);
                    fileLength = stream.Length;
                }
                catch (Exception ex) when (ex is FileNotFoundException or DirectoryNotFoundException)
                {
                    httpContext.Response.StatusCode = StatusCodes.Status404NotFound;
                    return;
                }
                catch (UnauthorizedAccessException ex)
                {
                    var logger = httpContext.RequestServices.GetService<ILogger<LocalFileStreamResult>>();
                    logger?.LogWarning(ex, "Permission denied reading direct-library audio file {FilePath}", _fullPath);
                    httpContext.Response.StatusCode = StatusCodes.Status503ServiceUnavailable;
                    return;
                }
            }
            else
            {
                fileLength = fileInfo.Length;
            }

            var effectiveETag = string.IsNullOrWhiteSpace(_etag)
                ? $"{fileLength:x}-{fileInfo.LastWriteTimeUtc.Ticks:x}"
                : _etag;

            httpContext.Response.Headers.XContentTypeOptions = "nosniff";
            httpContext.Response.Headers.CacheControl = _cacheControl;
            if (_extraHeaders != null)
            {
                foreach (var (key, value) in _extraHeaders)
                    httpContext.Response.Headers[key] = value;
            }

            var formattedETag = $"\"{effectiveETag.Trim('"')}\"";
            httpContext.Response.Headers.ETag = formattedETag;

            if ((HttpMethods.IsGet(httpContext.Request.Method) || isHead) &&
                StorageObjectResult.MatchesIfNoneMatch(httpContext.Request.Headers.IfNoneMatch, formattedETag))
            {
                httpContext.Response.StatusCode = StatusCodes.Status304NotModified;
                return;
            }

            var effectiveRangeHeader = StorageObjectResult.MatchesIfRange(
                httpContext.Request.Headers.IfRange,
                formattedETag)
                ? httpContext.Request.Headers.Range.ToString()
                : string.Empty;
            var range = RangeRequestParser.Parse(
                effectiveRangeHeader,
                fileLength);
            httpContext.Response.Headers.AcceptRanges = "bytes";
            httpContext.Response.ContentType = _contentType;

            if (range.Kind == RangeKind.Unsatisfiable)
            {
                httpContext.Response.StatusCode = StatusCodes.Status416RangeNotSatisfiable;
                httpContext.Response.Headers.ContentRange = $"bytes */{fileLength}";
                return;
            }

            httpContext.Response.StatusCode = range.Kind == RangeKind.Partial
                ? StatusCodes.Status206PartialContent
                : StatusCodes.Status200OK;
            httpContext.Response.ContentLength = range.Length;
            if (range.Kind == RangeKind.Partial)
            {
                var end = range.Offset + range.Length - 1;
                httpContext.Response.Headers.ContentRange =
                    $"bytes {range.Offset}-{end}/{fileLength}";
            }

            if (isHead || range.Length == 0 || stream == null)
                return;

            if (range.Offset > 0)
                stream.Seek(range.Offset, SeekOrigin.Begin);

            await StreamCopyHelper.CopyExactlyAsync(
                stream,
                httpContext.Response.Body,
                range.Length,
                cancellationToken,
                "直读音频文件流读取提前结束");
        }
        finally
        {
            if (stream != null)
                await stream.DisposeAsync();
        }
    }
}
