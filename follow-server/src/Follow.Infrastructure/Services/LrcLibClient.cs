using System.Net;
using System.Net.Http.Json;
using Follow.Core.Exceptions;
using Follow.Infrastructure.Options;
using Microsoft.Extensions.Options;

namespace Follow.Infrastructure.Services;

public sealed record LrcLibCandidate(long Id, string TrackName, string ArtistName, string? AlbumName,
    double Duration, bool Instrumental, string? SyncedLyrics, string? PlainLyrics);

public sealed class LrcLibClient(HttpClient client, IOptions<LrcLibOptions> options) : IDisposable
{
    private readonly SemaphoreSlim _gate = new(2, 2);
    private long _retryAfterUtcTicks;
    public bool Enabled => options.Value.Enabled;

    public Task<LrcLibCandidate?> GetAsync(long id, CancellationToken token) =>
        RequestAsync<LrcLibCandidate>($"api/get/{id}", token);

    public async Task<LrcLibCandidate[]> SearchAsync(string title, string? artist, CancellationToken token) =>
        await RequestAsync<LrcLibCandidate[]>(
            $"api/search?track_name={Encode(title)}&artist_name={Encode(artist)}", token) ?? [];

    public async Task<LrcLibCandidate?> MatchAsync(
        string title, string artist, string? album, long durationMilliseconds, CancellationToken token)
    {
        var duration = durationMilliseconds / 1000d;
        var query = $"track_name={Encode(title)}&artist_name={Encode(artist)}&album_name={Encode(album)}";
        if (duration is >= 1 and <= 3600)
            query += $"&duration={(int)Math.Round(duration)}";
        var exact = await RequestAsync<LrcLibCandidate>($"api/get?{query}", token);
        bool Matches(LrcLibCandidate item) =>
            Math.Abs(item.Duration - duration) <= 4 &&
            Normalize(item.TrackName) == Normalize(title) &&
            Normalize(item.ArtistName) == Normalize(artist);
        if (exact != null && Matches(exact)) return exact;
        return (await SearchAsync(title, artist, token)).Where(Matches)
            .OrderByDescending(candidate => Normalize(candidate.AlbumName) == Normalize(album))
            .ThenByDescending(candidate => !string.IsNullOrWhiteSpace(candidate.SyncedLyrics))
            .ThenBy(candidate => Math.Abs(candidate.Duration - duration))
            .FirstOrDefault();
    }

    private async Task<T?> RequestAsync<T>(string path, CancellationToken token) where T : class
    {
        if (!Enabled) throw new DomainConflictException("当前未启用 LRCLIB。");
        await _gate.WaitAsync(token);
        try
        {
            if (DateTime.UtcNow.Ticks < Interlocked.Read(ref _retryAfterUtcTicks))
                throw new DomainConflictException("LRCLIB 请求暂受限，请稍后重试。");
            using var response = await client.GetAsync(path, token);
            if (response.StatusCode is HttpStatusCode.TooManyRequests or HttpStatusCode.ServiceUnavailable)
            {
                var retry = response.Headers.RetryAfter?.Date?.UtcDateTime ??
                    DateTime.UtcNow.Add(response.Headers.RetryAfter?.Delta ?? TimeSpan.FromMinutes(1));
                Interlocked.Exchange(ref _retryAfterUtcTicks, retry.Ticks);
                throw new DomainConflictException("LRCLIB 请求暂受限，请稍后重试。");
            }
            if (response.StatusCode == HttpStatusCode.NotFound) return null;
            response.EnsureSuccessStatusCode();
            return await response.Content.ReadFromJsonAsync<T>(cancellationToken: token);
        }
        finally
        {
            _gate.Release();
        }
    }

    public void Dispose()
    {
        _gate.Dispose();
        client.Dispose();
    }

    private static string Encode(string? text) => Uri.EscapeDataString(text?.Trim() ?? "");
    private static string Normalize(string? text) => text?.Normalize().Trim().ToUpperInvariant() ?? "";
}
