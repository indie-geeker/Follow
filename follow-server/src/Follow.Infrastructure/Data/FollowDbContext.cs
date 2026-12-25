using Follow.Core.Entities;
using Microsoft.EntityFrameworkCore;

namespace Follow.Infrastructure.Data;

public class FollowDbContext : DbContext
{
    public FollowDbContext(DbContextOptions<FollowDbContext> options) : base(options)
    {
    }

    public DbSet<User> Users => Set<User>();
    public DbSet<Track> Tracks => Set<Track>();
    public DbSet<Artist> Artists => Set<Artist>();
    public DbSet<Album> Albums => Set<Album>();
    public DbSet<Playlist> Playlists => Set<Playlist>();
    public DbSet<PlaylistTrack> PlaylistTracks => Set<PlaylistTrack>();
    public DbSet<PlayHistory> PlayHistories => Set<PlayHistory>();
    public DbSet<Favorite> Favorites => Set<Favorite>();
    public DbSet<Tag> Tags => Set<Tag>();
    public DbSet<TrackTag> TrackTags => Set<TrackTag>();
    public DbSet<UserSession> UserSessions => Set<UserSession>();
    public DbSet<UserInvitation> UserInvitations => Set<UserInvitation>();
    public DbSet<StorageDeletionJob> StorageDeletionJobs => Set<StorageDeletionJob>();
    public DbSet<MusicImportBatch> MusicImportBatches => Set<MusicImportBatch>();
    public DbSet<MusicImportItem> MusicImportItems => Set<MusicImportItem>();
    public DbSet<MusicImportFolderUpload> MusicImportFolderUploads => Set<MusicImportFolderUpload>();
    public DbSet<MusicImportUploadFile> MusicImportUploadFiles => Set<MusicImportUploadFile>();
    public DbSet<MusicImportUploadPart> MusicImportUploadParts => Set<MusicImportUploadPart>();
    public DbSet<MusicImportReviewGroup> MusicImportReviewGroups => Set<MusicImportReviewGroup>();
    public DbSet<TrackAudioRevision> TrackAudioRevisions => Set<TrackAudioRevision>();
    public DbSet<LibrarySyncRun> LibrarySyncRuns => Set<LibrarySyncRun>();
    public DbSet<AudioCacheSettings> AudioCacheSettings => Set<AudioCacheSettings>();
    public DbSet<AudioPrecacheTrack> AudioPrecacheTracks => Set<AudioPrecacheTrack>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        base.OnModelCreating(modelBuilder);
        NameCollation.Register(modelBuilder);

        // User
        modelBuilder.Entity<User>(entity =>
        {
            entity.HasIndex(e => e.Username).IsUnique();
            entity.HasIndex(e => e.Email).IsUnique();
            entity.Property(e => e.Role).HasConversion<string>();
        });

        modelBuilder.Entity<UserSession>(entity =>
        {
            entity.HasOne(e => e.User)
                .WithMany(u => u.Sessions)
                .HasForeignKey(e => e.UserId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.Property(e => e.RefreshTokenHash).HasMaxLength(32);
            entity.Property(e => e.PreviousRefreshTokenHash).HasMaxLength(32);
            entity.Property(e => e.DeviceName).HasMaxLength(64);
            entity.Property(e => e.ClientType).HasMaxLength(16);
            entity.Property(e => e.UserAgent).HasMaxLength(256);
            entity.Property(e => e.IpAddress).HasMaxLength(64);
            entity.Property(e => e.Version).IsConcurrencyToken();
            entity.HasIndex(e => e.RefreshTokenHash).IsUnique();
            entity.HasIndex(e => new { e.UserId, e.RevokedAt });
            entity.HasIndex(e => e.ExpiresAt);
        });

        modelBuilder.Entity<UserInvitation>(entity =>
        {
            entity.HasOne(e => e.CreatedByUser)
                .WithMany()
                .HasForeignKey(e => e.CreatedByUserId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.Property(e => e.TokenHash).HasMaxLength(32);
            entity.Property(e => e.Role).HasConversion<string>().HasMaxLength(16);
            entity.Property(e => e.IntendedEmail).HasMaxLength(320);
            entity.Property(e => e.Version).IsConcurrencyToken();
            entity.HasIndex(e => e.TokenHash).IsUnique();
            entity.HasIndex(e => new { e.ExpiresAt, e.UsedAt, e.RevokedAt });
        });

        modelBuilder.Entity<StorageDeletionJob>(entity =>
        {
            entity.Property(e => e.ObjectPath).HasMaxLength(1024);
            entity.Property(e => e.LastError).HasMaxLength(2048);
            entity.HasIndex(e => new { e.CompletedAt, e.NextAttemptAt });
        });

        modelBuilder.Entity<MusicImportBatch>(entity =>
        {
            entity.HasOne(e => e.RequestedByUser)
                .WithMany()
                .HasForeignKey(e => e.RequestedByUserId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.Property(e => e.ClientRequestId).HasMaxLength(64);
            entity.Property(e => e.SourceKind)
                .HasConversion<string>()
                .HasMaxLength(32)
                .HasDefaultValue(MusicImportSourceKind.MountedDirectory);
            entity.Property(e => e.RelativeDirectory).HasMaxLength(1024);
            entity.Property(e => e.Status).HasConversion<string>().HasMaxLength(32);
            entity.Property(e => e.LeaseOwner).HasMaxLength(128);
            entity.Property(e => e.LastErrorCode).HasMaxLength(64);
            entity.Property(e => e.LastError).HasMaxLength(2048);
            entity.Property(e => e.Version).IsConcurrencyToken();
            entity.HasIndex(e => new { e.RequestedByUserId, e.ClientRequestId })
                .IsUnique()
                .HasDatabaseName("UX_MusicImportBatches_RequestedByUser_ClientRequestId");
            entity.HasIndex(e => new { e.Status, e.LeaseExpiresAt });
        });

        modelBuilder.Entity<MusicImportFolderUpload>(entity =>
        {
            entity.HasOne(e => e.Batch).WithOne(e => e.FolderUpload)
                .HasForeignKey<MusicImportFolderUpload>(e => e.Id).OnDelete(DeleteBehavior.Cascade);
            entity.Property(e => e.FolderName).HasMaxLength(128);
            entity.Property(e => e.Version).IsConcurrencyToken();
            entity.HasIndex(e => new { e.ClosedAt, e.CompletedAt, e.ExpiresAt });
        });
        modelBuilder.Entity<MusicImportUploadFile>(entity =>
        {
            entity.HasOne(e => e.Upload).WithMany(e => e.Files)
                .HasForeignKey(e => e.UploadId).OnDelete(DeleteBehavior.Cascade);
            entity.HasOne(e => e.Item).WithOne()
                .HasForeignKey<MusicImportUploadFile>(e => e.Id).OnDelete(DeleteBehavior.Cascade);
            entity.Property(e => e.RelativePath).HasMaxLength(1024);
            entity.Property(e => e.Version).IsConcurrencyToken();
            entity.HasIndex(e => new { e.UploadId, e.RelativePath }).IsUnique();
        });
        modelBuilder.Entity<MusicImportUploadPart>(entity =>
        {
            entity.HasOne(e => e.File).WithMany(e => e.Parts)
                .HasForeignKey(e => e.FileId).OnDelete(DeleteBehavior.Cascade);
            entity.Property(e => e.Sha256).HasMaxLength(64);
            entity.Property(e => e.ObjectPath).HasMaxLength(1024);
            entity.HasIndex(e => new { e.FileId, e.PartNumber }).IsUnique();
        });

        modelBuilder.Entity<MusicImportItem>(entity =>
        {
            entity.HasOne(e => e.Batch)
                .WithMany(e => e.Items)
                .HasForeignKey(e => e.BatchId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasOne(e => e.Track)
                .WithMany()
                .HasForeignKey(e => e.TrackId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.HasOne(e => e.ReviewGroup)
                .WithMany(e => e.Items)
                .HasForeignKey(e => e.ReviewGroupId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.Property(e => e.RelativePath).HasMaxLength(1024);
            entity.Property(e => e.SourceKind)
                .HasConversion<string>()
                .HasMaxLength(32)
                .HasDefaultValue(MusicImportSourceKind.MountedDirectory);
            entity.Property(e => e.SourceReference).HasMaxLength(1024);
            entity.Property(e => e.StagingObjectPath).HasMaxLength(1024);
            entity.Property(e => e.SourceETag).HasMaxLength(256);
            entity.Property(e => e.OriginalFileName).HasMaxLength(512);
            entity.Property(e => e.Extension).HasMaxLength(16);
            entity.Property(e => e.Codec).HasMaxLength(32);
            entity.Property(e => e.Container).HasMaxLength(32);
            entity.Property(e => e.ExtractedTitle).HasMaxLength(512);
            entity.Property(e => e.ExtractedArtist).HasMaxLength(512);
            entity.Property(e => e.ExtractedAlbum).HasMaxLength(512);
            entity.Property(e => e.ContentSha256).HasMaxLength(32);
            entity.Property(e => e.FingerprintVersion).HasMaxLength(64);
            entity.Property(e => e.Status).HasConversion<string>().HasMaxLength(32);
            entity.Property(e => e.Stage).HasConversion<string>().HasMaxLength(32);
            entity.Property(e => e.Decision).HasConversion<string>().HasMaxLength(32);
            entity.Property(e => e.LeaseOwner).HasMaxLength(128);
            entity.Property(e => e.ObjectPath).HasMaxLength(1024);
            entity.Property(e => e.ErrorCode).HasMaxLength(64);
            entity.Property(e => e.ErrorMessage).HasMaxLength(2048);
            entity.Property(e => e.Version).IsConcurrencyToken();
            entity.HasIndex(e => new { e.BatchId, e.RelativePath }).IsUnique();
            entity.HasIndex(e => new { e.BatchId, e.Status });
            entity.HasIndex(e => new { e.Status, e.NextAttemptAt, e.LeaseExpiresAt });
            entity.HasIndex(e => new { e.ReviewGroupId, e.Decision });
        });

        modelBuilder.Entity<MusicImportReviewGroup>(entity =>
        {
            entity.HasOne(e => e.Batch)
                .WithMany(e => e.ReviewGroups)
                .HasForeignKey(e => e.BatchId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasOne(e => e.ExistingTrack)
                .WithMany()
                .HasForeignKey(e => e.ExistingTrackId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.HasOne(e => e.RecommendedItem)
                .WithMany()
                .HasForeignKey(e => e.RecommendedItemId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.HasOne(e => e.ConfirmedByUser)
                .WithMany()
                .HasForeignKey(e => e.ConfirmedByUserId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.Property(e => e.Status).HasConversion<string>().HasMaxLength(32);
            entity.Property(e => e.MatchKind).HasConversion<string>().HasMaxLength(32);
            entity.Property(e => e.RecommendationExplanation).HasMaxLength(2048);
            entity.Property(e => e.FingerprintVersion).HasMaxLength(64);
            entity.Property(e => e.ExpectedReplacementAudioVersion).HasMaxLength(64);
            entity.Property(e => e.ApplyErrorCode).HasMaxLength(64);
            entity.Property(e => e.ApplyErrorMessage).HasMaxLength(2048);
            entity.Property(e => e.Version).IsConcurrencyToken();
            entity.HasIndex(e => new { e.BatchId, e.Status });
            entity.HasIndex(e => e.ExistingTrackId);
            entity.HasIndex(e => new { e.Status, e.Version });
        });

        // Track
        modelBuilder.Entity<Track>(entity =>
        {
            entity.HasOne(e => e.Artist)
                .WithMany(a => a.Tracks)
                .HasForeignKey(e => e.ArtistId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.HasOne(e => e.Album)
                .WithMany(a => a.Tracks)
                .HasForeignKey(e => e.AlbumId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.Property(e => e.AudioStorageKind)
                .HasConversion<string>()
                .HasMaxLength(32)
                .HasDefaultValue(AudioStorageKind.ManagedObject);
            entity.Property(e => e.ExternalRelativePath).HasMaxLength(1024);
            entity.Property(e => e.CoverSource).HasMaxLength(16);
            entity.Property(e => e.FolderCoverSignature).HasMaxLength(64);
            entity.Property(e => e.ContentSha256).HasMaxLength(32);
            entity.Property(e => e.OriginalFileName).HasMaxLength(512);
            entity.Property(e => e.Codec).HasMaxLength(32);
            entity.Property(e => e.Container).HasMaxLength(32);
            entity.Property(e => e.FingerprintVersion).HasMaxLength(64);
            entity.HasIndex(e => e.ContentSha256, "UX_Tracks_ContentSha256")
                .IsUnique()
                .HasDatabaseName("UX_Tracks_ContentSha256")
                .HasFilter("\"ContentSha256\" IS NOT NULL AND \"AudioStorageKind\" = 'ManagedObject'");
            entity.HasIndex(e => e.ContentSha256, "IX_Tracks_ContentSha256")
                .HasDatabaseName("IX_Tracks_ContentSha256");
            entity.HasIndex(e => e.ExternalRelativePath)
                .IsUnique()
                .HasDatabaseName("UX_Tracks_ExternalRelativePath")
                .HasFilter("\"AudioStorageKind\" = 'ExternalLibrary' AND \"ExternalRelativePath\" IS NOT NULL");
            entity.HasIndex(e => e.MissingSince)
                .HasDatabaseName("IX_Tracks_MissingSince");
            entity.HasIndex(e => new { e.CreatedAt, e.Id })
                .HasDatabaseName("IX_Tracks_CreatedAt_Id");
            entity.HasIndex(e => new { e.AlbumId, e.DiscNumber, e.TrackNumber })
                .HasDatabaseName("IX_Tracks_AlbumId_DiscNumber_TrackNumber");
            entity.HasIndex(e => e.ExactDurationMilliseconds)
                .HasDatabaseName("IX_Tracks_ExactDurationMilliseconds");
            entity.HasIndex(e => new { e.FingerprintVersion, e.FingerprintAlgorithm });
        });

        modelBuilder.Entity<LibrarySyncRun>(entity =>
        {
            entity.HasOne(e => e.RequestedByUser)
                .WithMany()
                .HasForeignKey(e => e.RequestedByUserId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.Property(e => e.Trigger).HasConversion<string>().HasMaxLength(32);
            entity.Property(e => e.Status).HasConversion<string>().HasMaxLength(32).IsConcurrencyToken();
            entity.Property(e => e.ErrorSummary).HasMaxLength(2048);
            entity.Property(e => e.FailureDetailsJson).HasColumnType("jsonb");
            entity.Property(e => e.IgnoredDetailsJson).HasColumnType("jsonb");
            entity.Property(e => e.PendingMissingPathsJson).HasColumnType("jsonb");
            entity.HasIndex(e => e.CreatedAt);
            entity.HasIndex(e => e.Status);
            entity.HasIndex(e => e.Status, "UX_LibrarySyncRuns_Queued")
                .IsUnique().HasFilter("\"Status\" = 'Queued'");
        });

        modelBuilder.Entity<Track>().Property(track => track.MetadataLocked).IsConcurrencyToken();
        modelBuilder.Entity<Track>().Property(track => track.FilePath).IsConcurrencyToken();
        modelBuilder.Entity<Track>().Property(track => track.CoverSource).IsConcurrencyToken();

        modelBuilder.Entity<TrackAudioRevision>(entity =>
        {
            entity.HasOne(e => e.Track)
                .WithMany(e => e.AudioRevisions)
                .HasForeignKey(e => e.TrackId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.HasOne(e => e.ReviewGroup)
                .WithMany(e => e.AudioRevisions)
                .HasForeignKey(e => e.ReviewGroupId)
                .OnDelete(DeleteBehavior.Restrict);

            entity.HasOne(e => e.ActingUser)
                .WithMany()
                .HasForeignKey(e => e.ActingUserId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.HasOne(e => e.StorageDeletionJob)
                .WithMany()
                .HasForeignKey(e => e.StorageDeletionJobId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.Property(e => e.PreviousObjectPath).HasMaxLength(1024);
            entity.Property(e => e.ReplacementObjectPath).HasMaxLength(1024);
            entity.Property(e => e.PreviousContentSha256).HasMaxLength(32);
            entity.Property(e => e.ReplacementContentSha256).HasMaxLength(32);
            entity.Property(e => e.PreviousCodec).HasMaxLength(32);
            entity.Property(e => e.ReplacementCodec).HasMaxLength(32);
            entity.Property(e => e.PreviousContainer).HasMaxLength(32);
            entity.Property(e => e.ReplacementContainer).HasMaxLength(32);
            entity.Property(e => e.PreviousFingerprintVersion).HasMaxLength(64);
            entity.Property(e => e.ReplacementFingerprintVersion).HasMaxLength(64);
            entity.Property(e => e.CleanupStatus).HasConversion<string>().HasMaxLength(32);
            entity.Property(e => e.Version).IsConcurrencyToken();
            entity.HasIndex(e => new { e.TrackId, e.CreatedAt });
            entity.HasIndex(e => e.ReviewGroupId);
            entity.HasIndex(e => e.StorageDeletionJobId);
        });

        // Artist
        modelBuilder.Entity<Artist>(entity =>
        {
            entity.HasIndex(e => e.Name)
                .HasDatabaseName("IX_Artists_Name");
        });

        // Album
        modelBuilder.Entity<Album>(entity =>
        {
            entity.HasOne(e => e.Artist)
                .WithMany(a => a.Albums)
                .HasForeignKey(e => e.ArtistId)
                .OnDelete(DeleteBehavior.SetNull);

            entity.HasIndex(e => new { e.ArtistId, e.Title })
                .HasDatabaseName("IX_Albums_ArtistId_Title");
        });

        // Playlist
        modelBuilder.Entity<Playlist>(entity =>
        {
            entity.HasOne(e => e.User)
                .WithMany(u => u.Playlists)
                .HasForeignKey(e => e.UserId)
                .OnDelete(DeleteBehavior.Cascade);
        });

        // PlaylistTrack
        modelBuilder.Entity<PlaylistTrack>(entity =>
        {
            entity.HasOne(e => e.Playlist)
                .WithMany(p => p.PlaylistTracks)
                .HasForeignKey(e => e.PlaylistId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasOne(e => e.Track)
                .WithMany(t => t.PlaylistTracks)
                .HasForeignKey(e => e.TrackId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasIndex(e => new { e.PlaylistId, e.TrackId }).IsUnique();
        });

        // PlayHistory
        modelBuilder.Entity<PlayHistory>(entity =>
        {
            entity.HasOne(e => e.User)
                .WithMany(u => u.PlayHistories)
                .HasForeignKey(e => e.UserId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasOne(e => e.Track)
                .WithMany(t => t.PlayHistories)
                .HasForeignKey(e => e.TrackId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasIndex(e => new { e.UserId, e.TrackId })
                .IsUnique()
                .HasDatabaseName("UX_PlayHistories_UserId_TrackId");
            entity.HasIndex(e => new { e.UserId, e.PlayedAt })
                .HasDatabaseName("IX_PlayHistories_UserId_PlayedAt");
        });

        // Favorite
        modelBuilder.Entity<Favorite>(entity =>
        {
            entity.HasOne(e => e.User)
                .WithMany(u => u.Favorites)
                .HasForeignKey(e => e.UserId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasOne(e => e.Track)
                .WithMany(t => t.Favorites)
                .HasForeignKey(e => e.TrackId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasIndex(e => new { e.UserId, e.TrackId }).IsUnique();
        });

        modelBuilder.Entity<AudioCacheSettings>().Property(e => e.PrecacheQualities).HasMaxLength(64);
        modelBuilder.Entity<AudioPrecacheTrack>(entity =>
        {
            entity.HasOne(e => e.Track)
                .WithMany()
                .HasForeignKey(e => e.TrackId)
                .OnDelete(DeleteBehavior.Cascade);
            entity.HasIndex(e => e.TrackId).IsUnique();
        });

        // Tag
        modelBuilder.Entity<Tag>(entity =>
        {
            entity.HasIndex(e => e.Name).IsUnique();
        });

        // TrackTag
        modelBuilder.Entity<TrackTag>(entity =>
        {
            entity.HasOne(e => e.Track)
                .WithMany(t => t.TrackTags)
                .HasForeignKey(e => e.TrackId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasOne(e => e.Tag)
                .WithMany(t => t.TrackTags)
                .HasForeignKey(e => e.TagId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasIndex(e => new { e.TrackId, e.TagId }).IsUnique();
        });
    }

    public override int SaveChanges()
    {
        UpdateAuditFields();
        return base.SaveChanges();
    }

    public override Task<int> SaveChangesAsync(CancellationToken cancellationToken = default)
    {
        UpdateAuditFields();
        return base.SaveChangesAsync(cancellationToken);
    }

    internal async Task<bool> TryRenewMusicImportItemLeaseAsync(
        Guid itemId,
        string leaseOwner,
        DateTime now,
        DateTime leaseExpiresAt,
        CancellationToken cancellationToken)
    {
        if (Database.IsRelational())
        {
            return await MusicImportItems
                .Where(item => item.Id == itemId &&
                    item.Status == MusicImportItemStatus.Processing &&
                    item.LeaseOwner == leaseOwner &&
                    item.LeaseExpiresAt > now)
                .ExecuteUpdateAsync(setters => setters
                    .SetProperty(item => item.LeaseExpiresAt, leaseExpiresAt)
                    .SetProperty(item => item.UpdatedAt, now),
                    cancellationToken) == 1;
        }

        var item = await MusicImportItems.SingleOrDefaultAsync(
            candidate => candidate.Id == itemId,
            cancellationToken);
        if (item == null ||
            item.Status != MusicImportItemStatus.Processing ||
            !string.Equals(item.LeaseOwner, leaseOwner, StringComparison.Ordinal) ||
            item.LeaseExpiresAt is not DateTime currentExpiry ||
            currentExpiry <= now)
        {
            return false;
        }

        item.LeaseExpiresAt = leaseExpiresAt;
        item.UpdatedAt = now;
        // Heartbeats intentionally do not advance Version. The status/owner/expiry
        // predicate fences recovery, while a stable Version avoids making the
        // processor's primary tracked context stale on every heartbeat.
        await base.SaveChangesAsync(cancellationToken);
        return true;
    }

    private void UpdateAuditFields()
    {
        foreach (var entry in ChangeTracker.Entries<BaseEntity>())
        {
            if (entry.State == EntityState.Modified)
            {
                entry.Entity.UpdatedAt = DateTime.UtcNow;

                switch (entry.Entity)
                {
                    case MusicImportFolderUpload upload:
                        upload.Version++;
                        break;
                    case MusicImportUploadFile uploadFile:
                        uploadFile.Version++;
                        break;
                    case MusicImportBatch batch:
                        batch.Version++;
                        break;
                    case MusicImportItem item:
                        item.Version++;
                        break;
                    case MusicImportReviewGroup group:
                        group.Version++;
                        break;
                    case TrackAudioRevision revision:
                        revision.Version++;
                        break;
                }
            }
        }
    }
}
