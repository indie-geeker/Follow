namespace Follow.Infrastructure.Options;

public enum LibraryModeKind
{
    Managed = 0,
    Direct = 1
}

public sealed class LibraryOptions
{
    public const string SectionName = "Library";

    public string Mode { get; set; } = "Managed";
    public string DirectRoot { get; set; } = string.Empty;
    public string DirectAlias { get; set; } = "只读挂载的音乐库";
    public int ScanIntervalMinutes { get; set; } = 30;
    public bool EnableStartupScan { get; set; } = true;
    public bool ComputeSha256OnScan { get; set; }
    public int MissingCircuitBreakerMinTracks { get; set; } = 20;
    public int MissingCircuitBreakerPercent { get; set; } = 30;
    public long MaximumFileBytes { get; set; } = 2L * 1024 * 1024 * 1024;
    public int MaximumRelativePathLength { get; set; } = 1024;

    public LibraryRuntimeSettings ToRuntimeSettings()
    {
        var modeText = string.IsNullOrWhiteSpace(Mode) ? "Managed" : Mode.Trim();
        var mode = modeText.ToLowerInvariant() switch
        {
            "managed" => LibraryModeKind.Managed,
            "direct" => LibraryModeKind.Direct,
            _ => throw new InvalidOperationException(
                $"Library:Mode '{Mode}' 不受支持，仅允许 Managed 或 Direct。")
        };

        var directRoot = DirectRoot?.Trim() ?? string.Empty;
        var directAlias = string.IsNullOrWhiteSpace(DirectAlias)
            ? "只读挂载的音乐库"
            : DirectAlias.Trim();

        if (directAlias.Length is < 1 or > 128 ||
            directAlias.Contains('/') ||
            directAlias.Contains('\\') ||
            directAlias.Any(char.IsControl))
        {
            throw new InvalidOperationException(
                "Library:DirectAlias 必须为 1 到 128 个有效显示字符且不能包含路径分隔符或控制字符。");
        }

        if (mode == LibraryModeKind.Direct)
        {
            if (string.IsNullOrWhiteSpace(directRoot))
            {
                throw new InvalidOperationException(
                    "Library:Mode 为 Direct 时必须配置 Library:DirectRoot。");
            }

            if (!Path.IsPathFullyQualified(directRoot))
            {
                throw new InvalidOperationException(
                    "Library:DirectRoot 必须是绝对路径。");
            }

            directRoot = Path.TrimEndingDirectorySeparator(Path.GetFullPath(directRoot));
            var filesystemRoot = Path.GetPathRoot(directRoot);
            if (!string.IsNullOrEmpty(filesystemRoot) &&
                string.Equals(
                    directRoot,
                    Path.TrimEndingDirectorySeparator(filesystemRoot),
                    OperatingSystem.IsWindows()
                        ? StringComparison.OrdinalIgnoreCase
                        : StringComparison.Ordinal))
            {
                throw new InvalidOperationException(
                    "Library:DirectRoot 不能是文件系统根目录。");
            }
        }

        if (ScanIntervalMinutes is < 0 or > 10080)
            throw new InvalidOperationException("Library:ScanIntervalMinutes 必须在 0 到 10080 分钟之间。");
        if (MaximumFileBytes < 1)
            throw new InvalidOperationException("Library:MaximumFileBytes 必须大于 0。");
        if (MaximumRelativePathLength is < 1 or > 1024)
            throw new InvalidOperationException("Library:MaximumRelativePathLength 必须在 1 到 1024 之间。");

        if (MissingCircuitBreakerMinTracks < 1)
            throw new InvalidOperationException("Library:MissingCircuitBreakerMinTracks 必须大于 0。");
        if (MissingCircuitBreakerPercent is < 1 or > 100)
            throw new InvalidOperationException("Library:MissingCircuitBreakerPercent 必须在 1 到 100 之间。");

        return new LibraryRuntimeSettings
        {
            Mode = mode,
            DirectRoot = directRoot,
            DirectAlias = directAlias,
            ScanIntervalMinutes = ScanIntervalMinutes,
            EnableStartupScan = EnableStartupScan,
            ComputeSha256OnScan = ComputeSha256OnScan,
            MissingCircuitBreakerMinTracks = MissingCircuitBreakerMinTracks,
            MissingCircuitBreakerPercent = MissingCircuitBreakerPercent,
            MaximumFileBytes = MaximumFileBytes,
            MaximumRelativePathLength = MaximumRelativePathLength
        };
    }
}

public sealed class LibraryRuntimeSettings
{
    public LibraryModeKind Mode { get; init; } = LibraryModeKind.Managed;
    public string DirectRoot { get; init; } = string.Empty;
    public string DirectAlias { get; init; } = "只读挂载的音乐库";
    public int ScanIntervalMinutes { get; init; } = 30;
    public bool EnableStartupScan { get; init; } = true;
    public bool ComputeSha256OnScan { get; init; }
    public int MissingCircuitBreakerMinTracks { get; init; } = 20;
    public int MissingCircuitBreakerPercent { get; init; } = 30;
    public long MaximumFileBytes { get; init; } = 2L * 1024 * 1024 * 1024;
    public int MaximumRelativePathLength { get; init; } = 1024;

    public bool IsDirectMode => Mode == LibraryModeKind.Direct;
}
