namespace Follow.Core.Entities;

public sealed class MusicImportFolderUpload : BaseEntity
{
    public required MusicImportBatch Batch { get; set; }
    public required string FolderName { get; set; }
    public int ExpectedFileCount { get; set; }
    public long ExpectedBytes { get; set; }
    public DateTime ExpiresAt { get; set; }
    public DateTime? ManifestSealedAt { get; set; }
    public DateTime? CompletedAt { get; set; }
    public DateTime? ClosedAt { get; set; }
    public int Version { get; set; }
    public ICollection<MusicImportUploadFile> Files { get; set; } = [];
}

public sealed class MusicImportUploadFile : BaseEntity
{
    public Guid UploadId { get; set; }
    public required MusicImportFolderUpload Upload { get; set; }
    public required MusicImportItem Item { get; set; }
    public required string RelativePath { get; set; }
    public long Length { get; set; }
    public long LastModifiedMilliseconds { get; set; }
    public DateTime? CompletedAt { get; set; }
    public DateTime? CompletionLeaseUntil { get; set; }
    public DateTime? CleanupQueuedAt { get; set; }
    public int Version { get; set; }
    public ICollection<MusicImportUploadPart> Parts { get; set; } = [];
}

public sealed class MusicImportUploadPart : BaseEntity
{
    public Guid FileId { get; set; }
    public required MusicImportUploadFile File { get; set; }
    public int PartNumber { get; set; }
    public long Length { get; set; }
    public required string Sha256 { get; set; }
    public required string ObjectPath { get; set; }
    public DateTime? StoredAt { get; set; }
}
