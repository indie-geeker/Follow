using Follow.Core.Exceptions;
using Follow.Core.Services;
using Follow.Infrastructure.Options;
using Follow.Shared.DTOs;

namespace Follow.Infrastructure.Services;

public sealed class MusicImportDirectoryBrowser(
    MusicImportRuntimeSettings settings,
    LibraryRuntimeSettings? librarySettings = null)
{
    public MusicImportDirectoryPageDto Browse(
        string relativeDirectory = "",
        int page = 1,
        int pageSize = 20,
        CancellationToken cancellationToken = default)
    {
        PaginationPolicy.GetOffset(page, pageSize);
        cancellationToken.ThrowIfCancellationRequested();
        if (librarySettings?.IsDirectMode == true)
            throw new DomainConflictException("当前为直读音乐目录模式，不支持浏览导入源目录。");
        if (!settings.Enabled)
            throw new DomainConflictException("音乐库初始化尚未启用，请先配置服务器音乐根目录。");

        var selected = MusicImportPathPolicy.ResolveExistingDirectory(
            settings.SourceRoot, relativeDirectory, settings.MaximumRelativePathLength);
        var directories = new List<MusicImportDirectoryDto>();
        // Only enumerate immediate children; descending happens through a separate request.
        foreach (var child in new DirectoryInfo(selected.FullPath).EnumerateDirectories())
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (MusicImportPathPolicy.IsReparsePoint(child) || AudioFilePolicy.IsIgnoredSegment(child.Name)) continue;
            var childPath = selected.RelativePath.Length == 0
                ? child.Name
                : $"{selected.RelativePath}/{child.Name}";
            try
            {
                MusicImportPathPolicy.NormalizeRelativePath(childPath, settings.MaximumRelativePathLength);
            }
            catch (ArgumentException)
            {
                continue;
            }
            directories.Add(new MusicImportDirectoryDto(child.Name, childPath));
        }
        var ordered = directories.OrderBy(directory => directory.Name, StringComparer.OrdinalIgnoreCase)
            .ThenBy(directory => directory.Name, StringComparer.Ordinal).ToArray();
        var totalPages = (int)Math.Ceiling(ordered.Length / (double)pageSize);
        var currentPage = Math.Min(page, Math.Max(1, totalPages));
        var separator = selected.RelativePath.LastIndexOf('/');
        var parent = selected.RelativePath.Length == 0
            ? null
            : separator < 0 ? "" : selected.RelativePath[..separator];
        return new MusicImportDirectoryPageDto(
            selected.RelativePath,
            parent,
            ordered.Skip(PaginationPolicy.GetOffset(currentPage, pageSize)).Take(pageSize).ToArray(),
            ordered.Length,
            currentPage,
            pageSize,
            totalPages);
    }
}
