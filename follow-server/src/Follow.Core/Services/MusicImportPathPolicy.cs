using Follow.Core.Exceptions;

namespace Follow.Core.Services;

public static class MusicImportPathPolicy
{
    public const int DefaultMaximumRelativePathLength = 1024;

    public static ResolvedMusicImportPath Resolve(
        string sourceRoot,
        string relativePath,
        int maximumRelativePathLength = DefaultMaximumRelativePathLength)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(sourceRoot);
        ArgumentOutOfRangeException.ThrowIfLessThan(maximumRelativePathLength, 1);

        var normalizedRelativePath = NormalizeRelativePath(
            relativePath,
            maximumRelativePathLength);
        var normalizedRoot = Path.TrimEndingDirectorySeparator(
            Path.GetFullPath(sourceRoot));
        var fullPath = normalizedRelativePath.Length == 0
            ? normalizedRoot
            : Path.GetFullPath(Path.Combine(
                normalizedRoot,
                Path.Combine(normalizedRelativePath.Split('/'))));

        if (!IsWithinRoot(normalizedRoot, fullPath))
            throw new DomainValidationException("Path escapes the configured import root.", nameof(relativePath));

        return new ResolvedMusicImportPath(fullPath, normalizedRelativePath);
    }

    public static string NormalizeRelativePath(
        string relativePath,
        int maximumRelativePathLength = DefaultMaximumRelativePathLength)
    {
        ArgumentNullException.ThrowIfNull(relativePath);
        ArgumentOutOfRangeException.ThrowIfLessThan(maximumRelativePathLength, 1);

        if (Path.IsPathRooted(relativePath) ||
            relativePath.Contains('\\') ||
            relativePath.Any(char.IsControl))
        {
            throw new DomainValidationException("Import path must be a safe relative path.", nameof(relativePath));
        }

        var segments = relativePath
            .Split('/', StringSplitOptions.RemoveEmptyEntries)
            .Where(segment => segment != ".")
            .ToArray();
        if (segments.Any(segment => segment == ".."))
            throw new DomainValidationException("Parent path traversal is not allowed.", nameof(relativePath));

        var normalized = string.Join('/', segments);
        if (normalized.Length > maximumRelativePathLength)
        {
            throw new DomainValidationException(
                $"Import path exceeds {maximumRelativePathLength} characters.",
                nameof(relativePath));
        }

        return normalized;
    }

    public static ResolvedMusicImportPath ResolveExistingDirectory(
        string sourceRoot,
        string relativePath,
        int maximumRelativePathLength = DefaultMaximumRelativePathLength)
    {
        var resolved = Resolve(sourceRoot, relativePath, maximumRelativePathLength);
        var current = new DirectoryInfo(Path.GetFullPath(sourceRoot));
        EnsureDirectory(current);
        foreach (var segment in resolved.RelativePath.Split('/', StringSplitOptions.RemoveEmptyEntries))
        {
            current = new DirectoryInfo(Path.Combine(current.FullName, segment));
            EnsureDirectory(current);
        }
        return resolved;
    }

    private static void EnsureDirectory(DirectoryInfo directory)
    {
        if (!directory.Exists)
            throw new DirectoryNotFoundException("音乐目录不存在或已不可用，请刷新后重新选择。");
        if (IsReparsePoint(directory))
            throw new DomainValidationException("不支持选择符号链接目录。");
    }

    public static bool IsReparsePoint(FileSystemInfo entry)
    {
        ArgumentNullException.ThrowIfNull(entry);
        return entry.LinkTarget != null ||
            (entry.Attributes & FileAttributes.ReparsePoint) != 0;
    }

    public static bool IsWithinRoot(string root, string candidate)
    {
        var comparison = OperatingSystem.IsWindows()
            ? StringComparison.OrdinalIgnoreCase
            : StringComparison.Ordinal;
        if (string.Equals(root, candidate, comparison)) return true;

        var rootWithSeparator = Path.EndsInDirectorySeparator(root) ? root : root + Path.DirectorySeparatorChar;
        return candidate.StartsWith(rootWithSeparator, comparison);
    }
}

public sealed record ResolvedMusicImportPath(
    string FullPath,
    string RelativePath);
