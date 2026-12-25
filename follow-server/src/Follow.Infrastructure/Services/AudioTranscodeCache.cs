using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Follow.Core.Interfaces;
using Follow.Infrastructure.Options;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace Follow.Infrastructure.Services;

public sealed class TranscodingOptions
{
    public bool Enabled { get; set; } = true;
    public string FfmpegExecutablePath { get; set; } = "ffmpeg";
    public string? CacheDirectory { get; set; }
    public long MaxCacheBytes { get; set; } = 4L * 1024 * 1024 * 1024;
    public int MaxConcurrentJobs { get; set; } = 2;
    public int FfmpegThreads { get; set; } = 2;
    public int DisconnectGraceSeconds { get; set; } = 15;
    public int JobTimeoutSeconds { get; set; } = 120;
    public int MaxSourceDurationSeconds { get; set; } = 3600;
}

public sealed record TranscodedAudio(FileStream Stream, string ETag);

/// <param name="FreeDiskBytes">Free space on the cache's disk, or null when it cannot be read.</param>
public sealed record TranscodeCacheUsage(long Bytes, int Files, long? FreeDiskBytes);

public sealed class AudioTranscodeCache(
    IOptions<TranscodingOptions> options,
    StorageRuntimeSettings storageSettings,
    LibraryRuntimeSettings library,
    IStorageService storage,
    ILogger<AudioTranscodeCache> logger) : BackgroundService
{
    public static IReadOnlyDictionary<string, int> Profiles { get; } =
        new Dictionary<string, int>(StringComparer.Ordinal) { ["high"] = 256, ["medium"] = 192, ["low"] = 128 };
    private readonly object _lock = new();
    private readonly SemaphoreSlim _trimGate = new(1, 1);
    private readonly Dictionary<string, Job> _jobs = new(StringComparer.Ordinal);
    private readonly List<Preparation> _pendingPreparations = [];
    private Preparation? _preparing;
    private readonly SemaphoreSlim _slots = new(Math.Clamp(options.Value.MaxConcurrentJobs, 1, 8));
    private readonly CancellationTokenSource _stopping = new();
    private string? _directory;
    private volatile bool _available;
    private long _limitOverride;
    private volatile IReadOnlySet<string> _pinned = new HashSet<string>();

    /// <summary>How many upcoming tracks one listener may have converted ahead of time.</summary>
    public const int MaxPreparedTracks = 3;

    public bool Available => _available;
    public bool Enabled => options.Value.Enabled;
    public long DefaultMaxCacheBytes => options.Value.MaxCacheBytes;
    public long MaxCacheBytes => Interlocked.Read(ref _limitOverride) is > 0 and var limit ? limit : DefaultMaxCacheBytes;

    /// <summary>Replaces the deployment's size limit; null returns to it. Takes effect at the next trim.</summary>
    public void SetMaxCacheBytes(long? limit) => Interlocked.Exchange(ref _limitOverride, limit ?? 0);

    /// <summary>Names the files that are evicted last, whether or not they exist yet.</summary>
    internal void SetPinned(IEnumerable<string> keys) => _pinned = keys.ToHashSet(StringComparer.Ordinal);

    public TranscodeCacheUsage GetUsage()
    {
        if (_directory is not { } directory) return new TranscodeCacheUsage(0, 0, null);
        long bytes = 0;
        var files = 0;
        long? free = null;
        try
        {
            foreach (var file in EnumerateCacheFiles())
            {
                bytes += file.Length;
                files++;
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        try
        {
            // Unix answers for the mount that holds the path; Windows only accepts a drive.
            free = new DriveInfo(OperatingSystem.IsWindows() ? Path.GetPathRoot(directory)! : directory)
                .AvailableFreeSpace;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException) { }
        return new TranscodeCacheUsage(bytes, files, free);
    }

    /// <summary>The size of a finished conversion, or null when there is none. Does not count as use.</summary>
    internal long? GetCachedLength(string key)
    {
        if (_directory == null) return null;
        var file = new FileInfo(Path.Combine(_directory, key + ".m4a"));
        return file.Exists ? file.Length : null;
    }

    /// <summary>Whether converting needs a temporary copy of the source next to the cache.</summary>
    internal bool NeedsSourceCopy(TrackAudioMedia media) =>
        media.FullFilePath == null && storage is not LocalFileStorageService;

    private IEnumerable<FileInfo> EnumerateCacheFiles() =>
        new DirectoryInfo(_directory!).EnumerateFiles("*.m4a")
            .Where(file => file.Name.Length == 68 && file.Name[..64].All(Uri.IsHexDigit));

    public bool ShouldTranscode(TrackAudioMedia media, string quality)
    {
        if (!Available || !Profiles.TryGetValue(quality, out var bitrate) ||
            TryGetDemuxer(media.ContentType) == null ||
            media.Facts.ExactDurationMilliseconds is not > 0 ||
            media.Facts.ExactDurationMilliseconds > (long)options.Value.MaxSourceDurationSeconds * 1000)
            return false;
        return !(media.Facts.IsLossless == false && media.Facts.BitRateKbps is > 0 &&
                 media.Facts.BitRateKbps <= bitrate && media.ContentType is "audio/mpeg" or "audio/aac" or "audio/mp4");
    }

    public async Task<TranscodedAudio?> TryOpenCachedAsync(TrackAudioMedia media, string quality, CancellationToken token)
    {
        var directory = _directory;
        if (!Available || directory == null || !Profiles.ContainsKey(quality))
            return null;
        var (key, _) = await LocateAsync(media, quality, token);
        if (key == null)
            return null;
        var path = Path.Combine(directory, key + ".m4a");
        lock (_lock)
            return TryOpen(path, key);
    }

    /// <summary>The cache key of the source as it is now, or null when it has no version to tell apart.</summary>
    internal async Task<(string? Key, StorageObjectMetadata? Source)> LocateAsync(
        TrackAudioMedia media, string quality, CancellationToken token)
    {
        var source = media.ManagedObjectPath == null ? null :
            await storage.GetObjectMetadataAsync(media.ManagedObjectPath, token)
            ?? throw new FileNotFoundException("Audio source was removed.");
        var version = source?.ETag ?? media.ETag;
        if (string.IsNullOrEmpty(version) && media.Facts.ContentSha256 is { Length: > 0 } hash)
            version = Convert.ToHexString(hash);
        if (string.IsNullOrEmpty(version))
            return (null, source);
        return (Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(
            $"aac-lc-v1:{media.TrackId:N}:{media.ManagedObjectPath}:{version}:{source?.Length ?? media.KnownLength}:{quality}"))), source);
    }

    private static string? TryGetDemuxer(string? contentType) => contentType switch
    {
        "audio/flac" or "audio/x-flac" => "flac",
        "audio/wav" or "audio/x-wav" => "wav",
        "audio/aiff" or "audio/x-aiff" => "aiff",
        "audio/mpeg" => "mp3",
        "audio/ogg" => "ogg",
        "audio/mp4" or "audio/x-m4a" or "audio/m4a" => "mov",
        "audio/aac" or "audio/x-aac" => "aac",
        _ => null
    };

    public async Task<TranscodedAudio> OpenAsync(TrackAudioMedia media, string quality, CancellationToken token)
    {
        var (key, source) = await LocateAsync(media, quality, token);
        if (key == null)
            throw new IOException("Audio source lacks a version identifier.");
        var directory = _directory ?? throw new IOException("Audio cache is unavailable.");
        var path = Path.Combine(directory, key + ".m4a");

        Job job;
        lock (_lock)
        {
            if (TryOpen(path, key) is { } cached) return cached;
            if (_jobs.TryGetValue(path, out job!) &&
                (job.Completion.IsFaulted || job.Completion.IsCanceled))
            {
                RemoveJobLocked(path, job);
                job = null!;
            }
            if (job == null)
            {
                if (_jobs.Count >= 16) throw new IOException("Audio transcode queue is full.");
                job = StartJobLocked(media, source, quality, path, prepared: false);
            }
            else
            {
                CancelIdleTimerLocked(job);
                job.Waiters++;
            }
        }

        try
        {
            var completionTask = await job.CompletionSource.Task.WaitAsync(token);
            await completionTask.WaitAsync(token);
            lock (_lock)
                return TryOpen(path, key) ?? throw new IOException("Transcode output is missing.");
        }
        finally
        {
            lock (_lock)
            {
                if (--job.Waiters == 0)
                {
                    if (job.Completion.IsCompleted)
                    {
                        CancelIdleTimerLocked(job);
                        RemoveAndDisposeJobLocked(path, job);
                    }
                    else if (!job.Prepared)
                    {
                        var graceSeconds = Math.Clamp(options.Value.DisconnectGraceSeconds, 0, 120);
                        if (graceSeconds == 0)
                        {
                            RemoveJobLocked(path, job);
                            TryCancel(job.Cancellation);
                        }
                        else
                        {
                            ScheduleIdleCancelLocked(path, job, TimeSpan.FromSeconds(graceSeconds));
                        }
                    }
                }
            }
        }
    }

    /// <summary>
    /// Converts what a listener will probably play next, once nobody is waiting for a conversion.
    /// Replaces whatever the same listener asked for before that has not started yet.
    /// </summary>
    public void Prepare(string owner, IEnumerable<TrackAudioMedia> upcoming, string quality)
    {
        var wanted = upcoming.Where(media => ShouldTranscode(media, quality))
            .Take(MaxPreparedTracks)
            .Select(media => new Preparation(owner, media, quality))
            .ToArray();
        lock (_lock)
        {
            _pendingPreparations.RemoveAll(item => item.Owner == owner);
            if (_preparing?.Owner == owner) _preparing.Superseded = true;
            foreach (var item in wanted) EnqueueLocked(item);
            StartNextPreparationLocked();
        }
    }

    /// <summary>
    /// Converts one track for later. Comes after every listener and whatever they play next, and
    /// starts over when a listener needs its slot. Call it for one track at a time.
    /// </summary>
    internal async Task PrecacheAsync(TrackAudioMedia media, string quality, CancellationToken token)
    {
        var item = new Preparation("", media, quality) { Precached = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        lock (_lock)
        {
            EnqueueLocked(item);
            StartNextPreparationLocked();
        }
        try
        {
            await item.Precached.Task.WaitAsync(token);
        }
        finally
        {
            lock (_lock)
            {
                item.Superseded = true;
                _pendingPreparations.Remove(item);
            }
        }
    }

    /// <summary>Queues behind what listeners play next, but ahead of tracks that are only pre-cached.</summary>
    private void EnqueueLocked(Preparation item, bool first = false)
    {
        var index = first ? 0 : _pendingPreparations.FindIndex(other => other.Precached != null);
        if (item.Precached != null || index < 0) index = _pendingPreparations.Count;
        _pendingPreparations.Insert(index, item);
    }

    private void StartNextPreparationLocked()
    {
        if (_preparing != null || _jobs.Count > 0 || _pendingPreparations.Count == 0 ||
            !_available || _stopping.IsCancellationRequested)
            return;
        var next = _preparing = _pendingPreparations[0];
        _pendingPreparations.RemoveAt(0);
        _ = Task.Run(() => RunPreparationAsync(next));
    }

    private async Task RunPreparationAsync(Preparation item)
    {
        var requeue = false;
        try
        {
            var (key, source) = await LocateAsync(item.Media, item.Quality, _stopping.Token);
            if (key == null || _directory == null) return;
            var path = Path.Combine(_directory, key + ".m4a");
            Job job;
            lock (_lock)
            {
                if (_jobs.Count > 0)
                {
                    // A listener came first. Whatever they are waiting for need not be prepared again.
                    requeue = item.Precached != null || !_jobs.ContainsKey(path);
                    return;
                }
                if (TryOpen(path, key) is { } cached)
                {
                    cached.Stream.Dispose();
                    return;
                }
                job = StartJobLocked(item.Media, source, item.Quality, path, prepared: true);
            }
            try
            {
                await job.Completion;
            }
            catch (OperationCanceledException) when (job.Yielded)
            {
                requeue = true;
            }
        }
        catch (Exception ex)
        {
            // Playback converts the track itself when its turn comes.
            if (item.Precached != null)
                item.Precached.TrySetException(ex);
            else if (!_stopping.IsCancellationRequested)
                logger.LogInformation(ex, "Could not prepare track {TrackId} ahead of playback", item.Media.TrackId);
        }
        finally
        {
            lock (_lock)
            {
                _preparing = null;
                if (requeue && !item.Superseded) EnqueueLocked(item, first: true);
                else item.Precached?.TrySetResult();
                StartNextPreparationLocked();
            }
        }
    }

    /// <summary>Stops a preparation nobody listens to, so that its slot goes to someone who waits.</summary>
    private void YieldPreparation()
    {
        lock (_lock)
        {
            var (path, job) = _jobs.FirstOrDefault(pair =>
                pair.Value is { Prepared: true, Waiters: 0, Completion.IsCompleted: false });
            if (job == null) return;
            job.Yielded = true;
            RemoveJobLocked(path, job);
            TryCancel(job.Cancellation);
        }
    }

    private Job StartJobLocked(TrackAudioMedia media, StorageObjectMetadata? source, string quality,
        string path, bool prepared)
    {
        var job = new Job { Prepared = prepared, Waiters = prepared ? 0 : 1 };
        var token = job.Cancellation.Token;
        _jobs.Add(path, job);
        var completion = Task.Run(
            () => GenerateAsync(media, source?.Length, source?.ETag, Profiles[quality], path, prepared, token),
            CancellationToken.None);
        job.CompletionSource.SetResult(completion);
        _ = completion.ContinueWith(done =>
        {
            _ = done.Exception;
            lock (_lock)
            {
                if (done.IsFaulted || done.IsCanceled)
                {
                    RemoveJobLocked(path, job);
                }
                if (job.Waiters == 0)
                {
                    CancelIdleTimerLocked(job);
                    RemoveAndDisposeJobLocked(path, job);
                }
            }
        }, CancellationToken.None, TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);
        return job;
    }

    private async Task GenerateAsync(TrackAudioMedia media, long? sourceLength, string? sourceETag,
        int bitrate, string output, bool prepared, CancellationToken cancellationToken)
    {
        using var queueWait = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, _stopping.Token);
        if (!_slots.Wait(0))
        {
            if (!prepared) YieldPreparation();
            await _slots.WaitAsync(queueWait.Token);
        }
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, _stopping.Token);
        deadline.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(options.Value.JobTimeoutSeconds, 5, 600)));
        var token = deadline.Token;
        var prefix = Path.Combine(Path.GetDirectoryName(output)!, Guid.NewGuid().ToString("N"));
        var tempOutput = prefix + ".tmp";
        var tempInput = prefix + ".source";
        try
        {
            var input = media.FullFilePath;
            if (input == null && storage is LocalFileStorageService local && media.ManagedObjectPath != null)
                input = local.ResolveMediaPath(media.ManagedObjectPath);
            if (input == null)
            {
                if (media.ManagedObjectPath == null || sourceLength is not (> 0 and <= 2147483648))
                    throw new IOException("Audio source exceeds the transcode input limit.");
                await using (var copy = new FileStream(tempInput, FileMode.CreateNew, FileAccess.Write, FileShare.None, 65536, true))
                    await storage.CopyRangeToAsync(media.ManagedObjectPath, 0, sourceLength.Value, copy, token);
                input = tempInput;
            }

            var demuxer = TryGetDemuxer(media.ContentType)
                ?? throw new IOException("Audio source type is unsupported for transcoding.");
            var ffmpegThreads = Math.Clamp(options.Value.FfmpegThreads, 1, 4)
                .ToString(System.Globalization.CultureInfo.InvariantCulture);
            await RunFfmpegAsync([
                "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
                "-protocol_whitelist", "file", "-f", demuxer, "-i", input,
                "-map", "0:a:0", "-vn", "-sn", "-dn", "-map_metadata", "-1",
                "-t", options.Value.MaxSourceDurationSeconds.ToString(System.Globalization.CultureInfo.InvariantCulture),
                "-threads", ffmpegThreads, "-c:a", "aac", "-b:a", $"{bitrate}k", "-ar", "44100", "-ac", "2",
                "-movflags", "+faststart", "-f", "ipod", tempOutput
            ], token);
            if (media.ManagedObjectPath != null)
            {
                var version = await storage.GetObjectMetadataAsync(media.ManagedObjectPath, token);
                if (version?.Length != sourceLength || version?.ETag != sourceETag)
                    throw new IOException("Audio source changed during transcoding.");
            }
            else
            {
                var source = new FileInfo(input);
                if (!source.Exists || $"{source.Length:x}-{source.LastWriteTimeUtc.Ticks:x}" != media.ETag)
                    throw new IOException("Audio source changed during transcoding.");
            }
            var info = new FileInfo(tempOutput);
            if (!info.Exists || info.Length == 0 || info.Length > MaxCacheBytes)
                throw new IOException("Transcode output exceeds cache limits or is empty.");
            token.ThrowIfCancellationRequested();
            await _trimGate.WaitAsync(token);
            try
            {
                token.ThrowIfCancellationRequested();
                TrimCache(incomingBytes: info.Length);
                lock (_lock)
                {
                    token.ThrowIfCancellationRequested();
                    File.Move(tempOutput, output, overwrite: true);
                }
            }
            finally
            {
                _trimGate.Release();
            }
        }
        finally
        {
            try
            {
                try { File.Delete(tempOutput); } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
                try { File.Delete(tempInput); } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
            }
            finally { _slots.Release(); }
        }
    }

    private static TranscodedAudio? TryOpen(string path, string key)
    {
        var fileInfo = new FileInfo(path);
        if (!fileInfo.Exists) return null;
        var now = DateTime.UtcNow;
        if (now - fileInfo.LastWriteTimeUtc > TimeSpan.FromMinutes(5))
        {
            try { File.SetLastWriteTimeUtc(path, now); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        }
        return new TranscodedAudio(
            new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete, 65536, true), key);
    }

    internal void TrimCache(long incomingBytes)
    {
        HashSet<string> activePaths;
        lock (_lock)
        {
            activePaths = new HashSet<string>(_jobs.Keys, StringComparer.Ordinal);
        }

        var limit = MaxCacheBytes;
        var pinned = _pinned;
        // Pinned files go last instead of never, so that playback always finds room.
        var files = EnumerateCacheFiles()
            .OrderBy(file => pinned.Contains(file.Name[..64]))
            .ThenBy(file => file.LastWriteTimeUtc).ToArray();
        var total = files.Sum(file => file.Length) + incomingBytes;
        foreach (var file in files)
        {
            if (total <= limit) break;
            if (activePaths.Contains(file.FullName)) continue;
            var length = file.Length;
            try
            {
                file.Delete();
                total -= length;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                logger.LogWarning(ex, "Could not delete expired transcode cache file {FileName}", file.Name);
            }
        }
        if (total > limit && incomingBytes > 0)
            throw new IOException("Audio cache is full.");
    }

    private void RemoveJobLocked(string path, Job job)
    {
        if (_jobs.TryGetValue(path, out var current) && ReferenceEquals(current, job))
            _jobs.Remove(path);
        StartNextPreparationLocked();
    }

    private void RemoveAndDisposeJobLocked(string path, Job job)
    {
        RemoveJobLocked(path, job);
        if (!job.Disposed)
        {
            job.Disposed = true;
            job.Cancellation.Dispose();
        }
    }

    private static void CancelIdleTimerLocked(Job job)
    {
        if (job.IdleCancelCts == null) return;
        TryCancel(job.IdleCancelCts);
        job.IdleCancelCts.Dispose();
        job.IdleCancelCts = null;
    }

    private void ScheduleIdleCancelLocked(string path, Job job, TimeSpan graceDelay)
    {
        CancelIdleTimerLocked(job);
        var idleCts = CancellationTokenSource.CreateLinkedTokenSource(_stopping.Token);
        job.IdleCancelCts = idleCts;
        _ = Task.Delay(graceDelay, idleCts.Token).ContinueWith(delayTask =>
        {
            if (delayTask.IsCanceled) return;
            lock (_lock)
            {
                if (!ReferenceEquals(job.IdleCancelCts, idleCts)) return;
                job.IdleCancelCts = null;
                idleCts.Dispose();
                if (job.Waiters == 0 && !job.Completion.IsCompleted)
                {
                    RemoveJobLocked(path, job);
                    TryCancel(job.Cancellation);
                }
            }
        }, CancellationToken.None, TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);
    }

    private static void TryCancel(CancellationTokenSource cts)
    {
        try { cts.Cancel(); }
        catch (ObjectDisposedException) { }
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!Enabled) return;
        using var stopRegistration = stoppingToken.Register(() => _stopping.Cancel());
        try
        {
            var settings = options.Value;
            _directory = settings.CacheDirectory ?? Path.Combine(
                storageSettings.Provider == StorageProviderKind.Local ? storageSettings.LocalRoot : Path.GetTempPath(),
                "_follow_transcode_cache");
            _directory = Path.GetFullPath(_directory);
            if (library.IsDirectMode && Follow.Core.Services.MusicImportPathPolicy.IsWithinRoot(library.DirectRoot, _directory))
                throw new IOException("Transcoding cache must be outside the read-only music library.");
            Directory.CreateDirectory(_directory);
            if (Follow.Core.Services.MusicImportPathPolicy.IsReparsePoint(new DirectoryInfo(_directory)))
                throw new IOException("Transcoding cache cannot use a symbolic link.");
            using (var probe = CancellationTokenSource.CreateLinkedTokenSource(stoppingToken))
            {
                probe.CancelAfter(TimeSpan.FromSeconds(10));
                var encoders = await RunFfmpegAsync(["-hide_banner", "-encoders"], probe.Token);
                _available = encoders.Split('\n').Any(line =>
                    line.TrimStart().Split(' ', StringSplitOptions.RemoveEmptyEntries).ElementAtOrDefault(1) == "aac");
            }
            if (!_available) return;
            try
            {
                RunMaintenancePass(cleanAllStaleTemps: true);
            }
            catch (Exception ex) when (!stoppingToken.IsCancellationRequested)
            {
                logger.LogWarning(ex, "Startup transcode cache sweep encountered an error");
            }
            using var timer = new PeriodicTimer(TimeSpan.FromMinutes(10));
            do
            {
                try
                {
                    RunMaintenancePass();
                }
                catch (Exception ex) when (!stoppingToken.IsCancellationRequested)
                {
                    logger.LogWarning(ex, "Transcode cache maintenance pass encountered an error; keeping transcoding active");
                }
            } while (await timer.WaitForNextTickAsync(stoppingToken));
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Audio transcoding unavailable");
        }
        finally { _available = false; }
    }

    private async Task<string> RunFfmpegAsync(IEnumerable<string> arguments, CancellationToken token)
    {
        var start = new ProcessStartInfo(options.Value.FfmpegExecutablePath)
        {
            UseShellExecute = false, RedirectStandardError = true, RedirectStandardOutput = true
        };
        foreach (var arg in arguments) start.ArgumentList.Add(arg);
        using var process = Process.Start(start) ?? throw new IOException("Could not start ffmpeg.");
        const int maxOutputBytes = 256 * 1024;
        const int maxErrorBytes = 64 * 1024;
        var stdout = ReadBoundedAsync(process.StandardOutput.BaseStream, maxOutputBytes, CancellationToken.None);
        var stderr = ReadBoundedAsync(process.StandardError.BaseStream, maxErrorBytes, CancellationToken.None);
        try
        {
            await process.WaitForExitAsync(token);
            var result = await stdout;
            var error = await stderr;
            if (process.ExitCode != 0)
            {
                logger.LogWarning("ffmpeg exited with code {ExitCode}: {Error}", process.ExitCode, error[..Math.Min(error.Length, 512)]);
                throw new IOException("Audio transcoding failed.");
            }
            return result;
        }
        catch (OperationCanceledException)
        {
            if (!process.HasExited)
            {
                try { process.Kill(entireProcessTree: true); }
                catch (Exception ex) when (ex is InvalidOperationException or System.ComponentModel.Win32Exception) { }
            }
            await process.WaitForExitAsync(CancellationToken.None);
            await Task.WhenAll(stdout, stderr);
            throw;
        }
    }

    private static async Task<string> ReadBoundedAsync(Stream stream, int maxBytes, CancellationToken token)
    {
        using var retained = new MemoryStream(Math.Min(maxBytes, 16 * 1024));
        var buffer = new byte[4096];
        while (true)
        {
            var read = await stream.ReadAsync(buffer, token);
            if (read == 0) break;
            var remaining = maxBytes - (int)retained.Length;
            if (remaining > 0)
                retained.Write(buffer, 0, Math.Min(remaining, read));
        }
        return Encoding.UTF8.GetString(retained.ToArray());
    }

    public override void Dispose()
    {
        base.Dispose();
        _stopping.Dispose();
        _slots.Dispose();
        _trimGate.Dispose();
    }

    internal void RunMaintenancePass(bool cleanAllStaleTemps = false)
    {
        if (string.IsNullOrEmpty(_directory)) return;
        _trimGate.Wait();
        try
        {
            TrimCache(0);
            var cutoff = cleanAllStaleTemps ? DateTime.UtcNow : DateTime.UtcNow.AddHours(-1);
            foreach (var file in new DirectoryInfo(_directory).EnumerateFiles("*"))
            {
                if ((file.Extension is ".source" or ".tmp") &&
                    Guid.TryParseExact(Path.GetFileNameWithoutExtension(file.Name), "N", out _) &&
                    (cleanAllStaleTemps || file.LastWriteTimeUtc < cutoff))
                {
                    try
                    {
                        file.Delete();
                    }
                    catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                    {
                        logger.LogWarning(ex, "Could not delete stale transcode temporary file {FileName}", file.Name);
                    }
                }
            }
        }
        finally
        {
            _trimGate.Release();
        }
    }

    private sealed class Preparation(string owner, TrackAudioMedia media, string quality)
    {
        public string Owner { get; } = owner;
        public TrackAudioMedia Media { get; } = media;
        public string Quality { get; } = quality;
        /// <summary>The listener has moved on, so an interrupted conversion is not worth resuming.</summary>
        public bool Superseded { get; set; }
        /// <summary>Set when nobody is about to play the track; completes once it needs no more work.</summary>
        public TaskCompletionSource? Precached { get; init; }
    }

    private sealed class Job
    {
        /// <summary>Started ahead of playback, so it goes on without anyone waiting for it.</summary>
        public bool Prepared { get; init; }
        public bool Yielded { get; set; }
        public CancellationTokenSource Cancellation { get; } = new();
        public CancellationTokenSource? IdleCancelCts { get; set; }
        public TaskCompletionSource<Task> CompletionSource { get; } =
            new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Task Completion => CompletionSource.Task.IsCompletedSuccessfully
            ? CompletionSource.Task.Result
            : CompletionSource.Task;
        public int Waiters { get; set; }
        public bool Disposed { get; set; }
    }
}
