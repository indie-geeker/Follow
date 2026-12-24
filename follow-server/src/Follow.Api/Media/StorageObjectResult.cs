using Follow.Core.Interfaces;
using Microsoft.Net.Http.Headers;

namespace Follow.Api.Media;

public sealed class StorageObjectResult : IResult
{
    public const string DefaultCacheControl = "private, no-cache";

    private readonly IStorageService _storageService;
    private readonly string _path;
    private readonly string _fallbackContentType;
    private readonly string _cacheControl;

    public StorageObjectResult(
        IStorageService storageService,
        string path,
        string fallbackContentType,
        string? cacheControl = null)
    {
        _storageService = storageService;
        _path = path;
        _fallbackContentType = fallbackContentType;
        _cacheControl = string.IsNullOrWhiteSpace(cacheControl)
            ? DefaultCacheControl
            : cacheControl;
    }

    public async Task ExecuteAsync(HttpContext httpContext)
    {
        var cancellationToken = httpContext.RequestAborted;
        var metadata = await _storageService.GetObjectMetadataAsync(_path, cancellationToken);
        if (metadata == null)
        {
            httpContext.Response.StatusCode = StatusCodes.Status404NotFound;
            return;
        }

        httpContext.Response.Headers.XContentTypeOptions = "nosniff";
        httpContext.Response.Headers.CacheControl = _cacheControl;

        string? formattedETag = null;
        if (!string.IsNullOrWhiteSpace(metadata.ETag))
        {
            formattedETag = $"\"{metadata.ETag.Trim('"')}\"";
            httpContext.Response.Headers.ETag = formattedETag;
        }

        if (formattedETag != null &&
            (HttpMethods.IsGet(httpContext.Request.Method) || HttpMethods.IsHead(httpContext.Request.Method)) &&
            MatchesIfNoneMatch(httpContext.Request.Headers.IfNoneMatch, formattedETag))
        {
            httpContext.Response.StatusCode = StatusCodes.Status304NotModified;
            return;
        }

        var effectiveRangeHeader = MatchesIfRange(httpContext.Request.Headers.IfRange, formattedETag)
            ? httpContext.Request.Headers.Range.ToString()
            : string.Empty;
        var range = RangeRequestParser.Parse(
            effectiveRangeHeader,
            metadata.Length);
        httpContext.Response.Headers.AcceptRanges = "bytes";
        // Object metadata is not an HTTP trust boundary. Every caller supplies a
        // route-controlled media type so an uploaded object cannot become active HTML.
        httpContext.Response.ContentType = _fallbackContentType;

        if (range.Kind == RangeKind.Unsatisfiable)
        {
            httpContext.Response.StatusCode = StatusCodes.Status416RangeNotSatisfiable;
            httpContext.Response.Headers.ContentRange = $"bytes */{metadata.Length}";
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
                $"bytes {range.Offset}-{end}/{metadata.Length}";
        }

        if (HttpMethods.IsHead(httpContext.Request.Method) || range.Length == 0)
            return;

        await _storageService.CopyRangeToAsync(
            _path,
            range.Offset,
            range.Length,
            httpContext.Response.Body,
            cancellationToken);
    }

    internal static bool MatchesIfNoneMatch(
        Microsoft.Extensions.Primitives.StringValues ifNoneMatchValues,
        string formattedETag)
    {
        if (ifNoneMatchValues.Count == 0) return false;
        if (!EntityTagHeaderValue.TryParse(formattedETag, out var currentTag))
            return false;
        if (!EntityTagHeaderValue.TryParseList(ifNoneMatchValues, out var requestTags) ||
            requestTags.Count == 0)
            return false;

        foreach (var tag in requestTags)
        {
            if (tag.Equals(EntityTagHeaderValue.Any) ||
                tag.Compare(currentTag, useStrongComparison: false))
            {
                return true;
            }
        }

        return false;
    }

    internal static bool MatchesIfRange(
        Microsoft.Extensions.Primitives.StringValues ifRangeValues,
        string? formattedETag)
    {
        if (ifRangeValues.Count == 0) return true;
        var raw = ifRangeValues.ToString().Trim();
        if (string.IsNullOrEmpty(raw)) return true;
        if (string.IsNullOrWhiteSpace(formattedETag)) return false;
        if (!EntityTagHeaderValue.TryParse(raw, out var requestedTag) ||
            !EntityTagHeaderValue.TryParse(formattedETag, out var currentTag))
        {
            return false;
        }
        return requestedTag.Compare(currentTag, useStrongComparison: true);
    }
}
