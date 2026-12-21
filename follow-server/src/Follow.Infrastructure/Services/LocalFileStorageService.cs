using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Options;
using Follow.Infrastructure.Storage;
using Microsoft.Extensions.Logging;

namespace Follow.Infrastructure.Services;

/// <summary>
/// Managed local-directory storage service implementing <see cref="IStorageService"/>.
/// Stores all managed objects atomically beneath a configured root directory without MinIO.
/// </summary>
public sealed class LocalFileStorageService : IStorageService
{
    private static readonly HashSet<string> TopLevelManagedDirectories =
        new(StringComparer.OrdinalIgnoreCase)
        {
            "tracks",
            "covers",
            "lyrics",
            "artists",
            "albums"
        };

    private readonly string _rootPath;
    private readonly ILogger<LocalFileStorageService> _logger;

    public LocalFileStorageService(
        StorageRuntimeSettings settings,
        ILogger<LocalFileStorageService> logger)
    {
        ArgumentNullException.ThrowIfNull(settings);
        _logger = logger ?? throw new ArgumentNullException(nameof(logger));

        if (settings.Provider != StorageProviderKind.Local ||
            string.IsNullOrWhiteSpace(settings.LocalRoot))
        {
            throw new InvalidOperationException(
                "LocalFileStorageService 需要有效的 Storage:LocalRoot 配置。");
        }

        _rootPath = Path.TrimEndingDirectorySeparator(Path.GetFullPath(settings.LocalRoot));
        InitializeRootDirectory();
    }

    public string RootPath => _rootPath;

    public async Task WriteObjectAsync(
        string objectPath,
        Stream source,
        long length,
        string contentType,
        CancellationToken cancellationToken = default)
    {
        ImportObjectPath.Validate(objectPath);
        ArgumentNullException.ThrowIfNull(source);
        ArgumentOutOfRangeException.ThrowIfLessThan(length, 1);
        if (!source.CanRead)
            throw new ArgumentException("Source stream must be readable.", nameof(source));
        if (string.IsNullOrWhiteSpace(contentType))
            throw new ArgumentException("Content type is required.", nameof(contentType));

        cancellationToken.ThrowIfCancellationRequested();
        var fullPath = ResolveSafePath(objectPath, createParentDirectories: true);
        await WriteAtomicallyAsync(
            fullPath,
            async (destination, ct) =>
                await StreamCopyHelper.CopyExactlyAsync(
                    source,
                    destination,
                    length,
                    ct,
                    "本地存储写入时源流提前结束"),
            cancellationToken);

        _logger.LogInformation("Wrote local managed import object: {ObjectName}", objectPath);
    }

    public async Task<string> UploadFileAsync(
        Stream fileStream,
        string fileName,
        string contentType,
        string? folder = null)
    {
        ArgumentNullException.ThrowIfNull(fileStream);
        if (!fileStream.CanRead)
            throw new ArgumentException("File stream must be readable.", nameof(fileStream));

        var normalizedFileName = StoragePathHelper.NormalizeFileName(fileName);
        var normalizedFolder = StoragePathHelper.NormalizeFolderPrefix(folder);
        var objectName = normalizedFolder == null
            ? $"{Guid.NewGuid()}/{normalizedFileName}"
            : $"{normalizedFolder}/{Guid.NewGuid()}/{normalizedFileName}";

        var fullPath = ResolveSafePath(objectName, createParentDirectories: true);
        await WriteAtomicallyAsync(
            fullPath,
            async (destination, ct) => await fileStream.CopyToAsync(destination, 64 * 1024, ct),
            CancellationToken.None);

        _logger.LogInformation("Uploaded file to local storage: {ObjectName}", objectName);
        return objectName;
    }

    public Task<StorageObjectMetadata?> GetObjectMetadataAsync(
        string filePath,
        CancellationToken cancellationToken = default)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (!StoragePathHelper.TryValidateRelativeObjectPath(filePath))
            return Task.FromResult<StorageObjectMetadata?>(null);

        string fullPath;
        try
        {
            fullPath = ResolveSafePath(filePath, createParentDirectories: false);
        }
        catch (InvalidOperationException)
        {
            throw;
        }
        catch (ArgumentException)
        {
            return Task.FromResult<StorageObjectMetadata?>(null);
        }

        var fileInfo = new FileInfo(fullPath);
        if (!fileInfo.Exists)
            return Task.FromResult<StorageObjectMetadata?>(null);

        if (MusicImportPathPolicy.IsReparsePoint(fileInfo))
            throw new InvalidOperationException("本地受管存储拒绝读取符号链接文件。");

        var etag = ComputeETag(fileInfo);
        return Task.FromResult<StorageObjectMetadata?>(
            new StorageObjectMetadata(fileInfo.Length, null, etag));
    }

    public async Task CopyRangeToAsync(
        string filePath,
        long offset,
        long length,
        Stream destination,
        CancellationToken cancellationToken = default)
    {
        ArgumentOutOfRangeException.ThrowIfNegative(offset);
        ArgumentOutOfRangeException.ThrowIfLessThan(length, 1);
        ArgumentNullException.ThrowIfNull(destination);
        cancellationToken.ThrowIfCancellationRequested();

        StoragePathHelper.ValidateRelativeObjectPath(filePath, nameof(filePath));
        var fullPath = ResolveSafePath(filePath, createParentDirectories: false);
        var fileInfo = new FileInfo(fullPath);
        if (!fileInfo.Exists)
            throw new FileNotFoundException("请求的受管存储对象不存在。", filePath);
        if (MusicImportPathPolicy.IsReparsePoint(fileInfo))
            throw new InvalidOperationException("本地受管存储拒绝读取符号链接文件。");

        await using var source = new FileStream(
            fullPath,
            FileMode.Open,
            FileAccess.Read,
            FileShare.Read | FileShare.Delete,
            64 * 1024,
            FileOptions.Asynchronous | FileOptions.SequentialScan);

        var requiredEnd = checked(offset + length);
        if (requiredEnd > source.Length)
            throw new IOException("本地存储对象长度小于请求的字节范围。");

        if (offset > 0)
            source.Seek(offset, SeekOrigin.Begin);

        await StreamCopyHelper.CopyExactlyAsync(
            source,
            destination,
            length,
            cancellationToken,
            "本地存储文件读取提前结束");
    }

    public Task<bool> DeleteFileAsync(string filePath)
    {
        if (!StoragePathHelper.TryValidateRelativeObjectPath(filePath))
            return Task.FromResult(false);

        try
        {
            var fullPath = ResolveSafePath(filePath, createParentDirectories: false);
            var fileInfo = new FileInfo(fullPath);
            if (!fileInfo.Exists)
            {
                // Outbox deletes are intentionally idempotent.
                return Task.FromResult(true);
            }

            if (MusicImportPathPolicy.IsReparsePoint(fileInfo))
            {
                _logger.LogError(
                    "Refusing to delete symlink inside local managed storage: {FilePath}",
                    filePath);
                return Task.FromResult(false);
            }

            File.Delete(fullPath);
            PruneEmptyParentDirectories(fileInfo.Directory);
            _logger.LogInformation("Deleted local managed file: {FilePath}", filePath);
            return Task.FromResult(true);
        }
        catch (FileNotFoundException)
        {
            return Task.FromResult(true);
        }
        catch (DirectoryNotFoundException)
        {
            return Task.FromResult(true);
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Error deleting local managed file: {FilePath}", filePath);
            return Task.FromResult(false);
        }
    }

    private void InitializeRootDirectory()
    {
        Directory.CreateDirectory(_rootPath);
        var rootInfo = new DirectoryInfo(_rootPath);
        if (MusicImportPathPolicy.IsReparsePoint(rootInfo))
        {
            throw new InvalidOperationException(
                "Storage:LocalRoot 不能是符号链接目录。");
        }

        // Probe writeability fail-closed at startup so container permissions issues surface immediately.
        var probePath = Path.Combine(_rootPath, $".follow-storage-probe-{Guid.NewGuid():N}.tmp");
        try
        {
            using (var stream = new FileStream(
                probePath,
                FileMode.CreateNew,
                FileAccess.Write,
                FileShare.None))
            {
                stream.WriteByte(0x46);
                stream.Flush(flushToDisk: false);
            }
        }
        catch (Exception ex)
        {
            throw new InvalidOperationException(
                $"本地托管存储目录不可写：{_rootPath}",
                ex);
        }
        finally
        {
            if (File.Exists(probePath))
            {
                try { File.Delete(probePath); } catch { /* ignore cleanup failure */ }
            }
        }
    }

    internal string ResolveMediaPath(string objectPath) => ResolveSafePath(objectPath, createParentDirectories: false);

    private string ResolveSafePath(string objectPath, bool createParentDirectories)
    {
        var validated = StoragePathHelper.ValidateRelativeObjectPath(objectPath);
        var segments = validated.Split('/');
        var fullPath = Path.GetFullPath(Path.Combine(_rootPath, Path.Combine(segments)));
        if (!IsWithinRoot(_rootPath, fullPath))
            throw new ArgumentException("存储对象路径越界。", nameof(objectPath));

        var current = new DirectoryInfo(_rootPath);
        if (!current.Exists || MusicImportPathPolicy.IsReparsePoint(current))
            throw new InvalidOperationException("本地托管存储根目录不可用或为符号链接。");

        for (var i = 0; i < segments.Length - 1; i++)
        {
            current = new DirectoryInfo(Path.Combine(current.FullName, segments[i]));
            if (current.Exists)
            {
                if (MusicImportPathPolicy.IsReparsePoint(current))
                    throw new InvalidOperationException("本地托管存储拒绝访问符号链接目录。");
            }
            else if (createParentDirectories)
            {
                current.Create();
            }
            else
            {
                // Directory does not exist; return resolved path so caller sees FileInfo.Exists == false.
                return fullPath;
            }
        }

        return fullPath;
    }

    private static async Task WriteAtomicallyAsync(
        string targetFullPath,
        Func<Stream, CancellationToken, Task> writeBodyAsync,
        CancellationToken cancellationToken)
    {
        var directory = Path.GetDirectoryName(targetFullPath)
            ?? throw new InvalidOperationException("无法确定存储对象的父目录。");
        var tempPath = Path.Combine(directory, $".{Guid.NewGuid():N}.tmp");

        try
        {
            FileStream OpenTempStream()
            {
                try
                {
                    return new FileStream(
                        tempPath,
                        FileMode.CreateNew,
                        FileAccess.Write,
                        FileShare.None,
                        64 * 1024,
                        FileOptions.Asynchronous | FileOptions.SequentialScan);
                }
                catch (DirectoryNotFoundException)
                {
                    // Concurrent PruneEmptyParentDirectories may remove a freshly empty parent directory; recreate once.
                    Directory.CreateDirectory(directory);
                    return new FileStream(
                        tempPath,
                        FileMode.CreateNew,
                        FileAccess.Write,
                        FileShare.None,
                        64 * 1024,
                        FileOptions.Asynchronous | FileOptions.SequentialScan);
                }
            }

            await using (var destination = OpenTempStream())
            {
                if (!OperatingSystem.IsWindows())
                {
                    File.SetUnixFileMode(
                        tempPath,
                        UnixFileMode.UserRead | UnixFileMode.UserWrite);
                }

                await writeBodyAsync(destination, cancellationToken);
                await destination.FlushAsync(cancellationToken);
            }

            // Re-verify target is not a symlink before moving into place.
            var targetInfo = new FileInfo(targetFullPath);
            if (targetInfo.Exists && MusicImportPathPolicy.IsReparsePoint(targetInfo))
                throw new InvalidOperationException("目标路径是符号链接，拒绝覆盖。");

            File.Move(tempPath, targetFullPath, overwrite: true);
        }
        catch
        {
            if (File.Exists(tempPath))
            {
                try { File.Delete(tempPath); } catch { /* preserve original exception */ }
            }
            throw;
        }
    }

    private void PruneEmptyParentDirectories(DirectoryInfo? directory)
    {
        var comparison = OperatingSystem.IsWindows()
            ? StringComparison.OrdinalIgnoreCase
            : StringComparison.Ordinal;

        var current = directory;
        while (current != null &&
               current.Exists &&
               !string.Equals(
                   Path.TrimEndingDirectorySeparator(current.FullName),
                   _rootPath,
                   comparison))
        {
            if (MusicImportPathPolicy.IsReparsePoint(current))
                break;

            var parent = current.Parent;
            if (parent != null &&
                string.Equals(
                    Path.TrimEndingDirectorySeparator(parent.FullName),
                    _rootPath,
                    comparison) &&
                TopLevelManagedDirectories.Contains(current.Name))
            {
                // Keep top-level managed namespace directories intact.
                break;
            }

            try
            {
                if (current.EnumerateFileSystemInfos().Any())
                    break;
                current.Delete(recursive: false);
            }
            catch
            {
                // Concurrent writes may populate the directory; stop pruning safely.
                break;
            }

            current = parent;
        }
    }

    private static string ComputeETag(FileInfo fileInfo) =>
        $"{fileInfo.Length:x}-{fileInfo.LastWriteTimeUtc.Ticks:x}";

    private static bool IsWithinRoot(string root, string candidate)
    {
        var comparison = OperatingSystem.IsWindows()
            ? StringComparison.OrdinalIgnoreCase
            : StringComparison.Ordinal;
        if (string.Equals(root, candidate, comparison))
            return false;

        var rootWithSeparator = root + Path.DirectorySeparatorChar;
        return candidate.StartsWith(rootWithSeparator, comparison);
    }
}
