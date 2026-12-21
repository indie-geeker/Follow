namespace Follow.Infrastructure.Options;

public enum StorageProviderKind
{
    Minio,
    Local
}

public sealed class StorageOptions
{
    public const string SectionName = "Storage";

    public string Provider { get; set; } = "Minio";
    public string LocalRoot { get; set; } = string.Empty;

    public StorageRuntimeSettings ToRuntimeSettings()
    {
        var providerText = string.IsNullOrWhiteSpace(Provider)
            ? "Minio"
            : Provider.Trim();

        StorageProviderKind provider = providerText.ToLowerInvariant() switch
        {
            "minio" => StorageProviderKind.Minio,
            "local" => StorageProviderKind.Local,
            _ => throw new InvalidOperationException(
                $"Storage:Provider '{Provider}' 不受支持，仅允许 Minio 或 Local。")
        };

        var localRoot = LocalRoot?.Trim() ?? string.Empty;
        if (provider == StorageProviderKind.Local)
        {
            if (string.IsNullOrWhiteSpace(localRoot))
            {
                throw new InvalidOperationException(
                    "Storage:Provider 为 Local 时必须配置 Storage:LocalRoot。");
            }

            if (!Path.IsPathFullyQualified(localRoot))
            {
                throw new InvalidOperationException(
                    "Storage:LocalRoot 必须是绝对路径。");
            }

            localRoot = Path.TrimEndingDirectorySeparator(Path.GetFullPath(localRoot));
            var filesystemRoot = Path.GetPathRoot(localRoot);
            if (!string.IsNullOrEmpty(filesystemRoot) &&
                string.Equals(
                    localRoot,
                    Path.TrimEndingDirectorySeparator(filesystemRoot),
                    OperatingSystem.IsWindows()
                        ? StringComparison.OrdinalIgnoreCase
                        : StringComparison.Ordinal))
            {
                throw new InvalidOperationException(
                    "Storage:LocalRoot 不能是文件系统根目录。");
            }
        }

        return new StorageRuntimeSettings
        {
            Provider = provider,
            LocalRoot = localRoot
        };
    }
}

public sealed class StorageRuntimeSettings
{
    public StorageProviderKind Provider { get; init; } = StorageProviderKind.Minio;
    public string LocalRoot { get; init; } = string.Empty;
}
