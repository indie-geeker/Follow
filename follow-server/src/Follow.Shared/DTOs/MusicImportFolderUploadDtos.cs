namespace Follow.Shared.DTOs;

public sealed record CreateMusicImportFolderUploadRequest(
    string ClientRequestId, string FolderName, int FileCount, long TotalBytes);
public sealed record MusicImportUploadFileRequest(string RelativePath, long Length, long LastModifiedMilliseconds);
public sealed record RegisterMusicImportUploadFilesRequest(IReadOnlyList<MusicImportUploadFileRequest> Files);
public sealed record MusicImportUploadPartDto(int PartNumber, long Length, string Sha256);
public sealed record MusicImportUploadFileDto(
    Guid Id, string RelativePath, long Length, long LastModifiedMilliseconds,
    bool Completed, IReadOnlyList<MusicImportUploadPartDto> Parts);
public sealed record MusicImportUploadFilePageDto(
    IReadOnlyList<MusicImportUploadFileDto> Files, int Page, int PageSize, int TotalCount);
public sealed record MusicImportFolderUploadDto(
    Guid Id, Guid BatchId, string FolderName, int ExpectedFileCount, long TotalBytes,
    int RegisteredFileCount, int CompletedFileCount, long UploadedBytes,
    int ChunkSize, int Concurrency, bool ManifestSealed, string Status, DateTime ExpiresAt);
