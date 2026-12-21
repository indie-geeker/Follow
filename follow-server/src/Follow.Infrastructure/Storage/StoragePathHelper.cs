namespace Follow.Infrastructure.Storage;

public static class StoragePathHelper
{
    public const int MaxObjectPathLength = 1024;

    public static string NormalizeFileName(string fileName)
    {
        ArgumentNullException.ThrowIfNull(fileName);
        var normalizedSeparators = fileName.Replace('\\', '/');
        var normalized = Path.GetFileName(normalizedSeparators).Trim();
        if (string.IsNullOrWhiteSpace(normalized) ||
            normalized is "." or ".." ||
            normalized.Any(char.IsControl))
        {
            throw new ArgumentException("文件名无效", nameof(fileName));
        }

        return normalized;
    }

    public static string? NormalizeFolderPrefix(string? folder)
    {
        if (string.IsNullOrWhiteSpace(folder))
            return null;

        var trimmed = folder.Trim().Trim('/');
        if (string.IsNullOrEmpty(trimmed))
            return null;

        ValidateRelativeObjectPath(trimmed, nameof(folder));
        return trimmed;
    }

    public static string ValidateRelativeObjectPath(
        string objectPath,
        string paramName = "objectPath")
    {
        ArgumentNullException.ThrowIfNull(objectPath, paramName);
        if (string.IsNullOrWhiteSpace(objectPath) ||
            objectPath.Length > MaxObjectPathLength ||
            objectPath.StartsWith('/') ||
            objectPath.EndsWith('/') ||
            objectPath.Contains('\\') ||
            objectPath.Contains("//", StringComparison.Ordinal) ||
            objectPath.Any(char.IsControl) ||
            Uri.TryCreate(objectPath, UriKind.Absolute, out _) ||
            objectPath.Split('/').Any(segment =>
                string.IsNullOrWhiteSpace(segment) ||
                segment is "." or ".." ||
                segment.Contains(':')))
        {
            throw new ArgumentException("受管存储对象路径无效。", paramName);
        }

        return objectPath;
    }

    public static bool TryValidateRelativeObjectPath(string? objectPath)
    {
        if (string.IsNullOrWhiteSpace(objectPath))
            return false;

        try
        {
            ValidateRelativeObjectPath(objectPath);
            return true;
        }
        catch (ArgumentException)
        {
            return false;
        }
    }
}
