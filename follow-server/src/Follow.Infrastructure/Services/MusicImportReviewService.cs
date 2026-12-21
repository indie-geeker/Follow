using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;

namespace Follow.Infrastructure.Services;

public sealed class MusicImportReviewService(
    FollowDbContext context,
    LibraryRuntimeSettings? librarySettings = null)
    : IMusicImportReviewService
{
    private void EnsureManagedMode()
    {
        if (librarySettings?.IsDirectMode == true)
            throw new DomainConflictException("当前为直读音乐目录模式，不支持修改导入复核任务。");
    }
    public async Task<MusicImportReviewBatchDto?> GetBatchReviewAsync(
        Guid batchId,
        int page = 1,
        int pageSize = 20,
        CancellationToken cancellationToken = default)
    {
        ValidatePage(page, pageSize);
        var batch = await context.MusicImportBatches
            .AsNoTracking()
            .SingleOrDefaultAsync(candidate => candidate.Id == batchId, cancellationToken);
        if (batch == null) return null;
        var statusCounts = await context.MusicImportReviewGroups
            .AsNoTracking()
            .Where(group => group.BatchId == batchId)
            .GroupBy(group => group.Status)
            .Select(group => new { Status = group.Key, Count = group.Count() })
            .ToDictionaryAsync(entry => entry.Status, entry => entry.Count, cancellationToken);
        var totalCount = statusCounts.Values.Sum();
        var groupIds = await context.MusicImportReviewGroups
            .AsNoTracking()
            .Where(group => group.BatchId == batchId)
            .OrderBy(group => group.CreatedAt)
            .ThenBy(group => group.Id)
            .Skip((page - 1) * pageSize)
            .Take(pageSize)
            .Select(group => group.Id)
            .ToListAsync(cancellationToken);
        var groups = await ProjectGroupDtosAsync(groupIds, cancellationToken);
        return new MusicImportReviewBatchDto(
            batch.Id,
            ContractName(batch.Status),
            batch.Version,
            new MusicImportReviewSummaryDto(
                Count(MusicImportReviewStatus.Open),
                Count(MusicImportReviewStatus.Confirmed),
                Count(MusicImportReviewStatus.Locked),
                Count(MusicImportReviewStatus.Applied),
                Count(MusicImportReviewStatus.Deferred),
                Count(MusicImportReviewStatus.Conflict),
                Count(MusicImportReviewStatus.Failed)),
            groups,
            totalCount,
            page,
            pageSize,
            TotalPages(totalCount, pageSize));

        int Count(MusicImportReviewStatus status) => statusCounts.GetValueOrDefault(status);
    }

    public async Task<MusicImportReviewGroupDto?> GetGroupAsync(
        Guid groupId,
        CancellationToken cancellationToken = default)
    {
        var projected = await ProjectGroupDtosAsync([groupId], cancellationToken);
        return projected.Length == 0 ? null : projected[0];
    }

    public async Task<MusicImportReviewGroupDto> SaveDecisionAsync(
        Guid groupId,
        Guid actingUserId,
        MusicImportReviewDecisionRequest request,
        CancellationToken cancellationToken = default)
    {
        EnsureManagedMode();
        ArgumentNullException.ThrowIfNull(request);
        if (actingUserId == Guid.Empty)
            throw new DomainValidationException("An acting administrator is required.", nameof(actingUserId));

        await using var transaction = await BeginTransactionIfRelationalAsync(cancellationToken);
        try
        {
            var group = await GroupQuery(tracking: true)
                .Include(candidate => candidate.Batch)
                .SingleOrDefaultAsync(candidate => candidate.Id == groupId, cancellationToken)
                ?? throw new DomainNotFoundException("Music import review group was not found.");
            if (group.Batch.Status != MusicImportBatchStatus.AwaitingReview)
                throw new DomainConflictException("批次当前状态不允许修改复核决定。");
            if (group.Status is MusicImportReviewStatus.Locked or
                MusicImportReviewStatus.Applied or
                MusicImportReviewStatus.Conflict or
                MusicImportReviewStatus.Failed)
            {
                throw new DomainConflictException("The review group is immutable in its current state.");
            }
            if (group.Version != request.ExpectedVersion)
                throw new MusicImportReviewConflictException(ToDto(group));
            if (!TryParseContractName(request.DecisionKind, out MusicImportDecisionKind kind))
                throw new DomainValidationException("The review decision kind is invalid.", nameof(request));

            var selectedIds = request.SelectedItemIds?.Distinct().ToArray() ?? [];
            ValidateDecision(group, kind, selectedIds);
            if (kind == MusicImportDecisionKind.ReplaceExistingTrack && group.ExistingTrack is { } target &&
                request.ExpectedExistingAudioVersion is { } expected && TrackAudioVersion.Create(target) != expected)
                throw new MusicImportReviewConflictException(ToDto(group));
            ApplyDecision(group, kind, selectedIds, actingUserId);
            await context.SaveChangesAsync(cancellationToken);
            if (transaction != null) await transaction.CommitAsync(cancellationToken);
            return ToDto(group);
        }
        catch (DbUpdateConcurrencyException)
        {
            if (transaction != null) await transaction.RollbackAsync(CancellationToken.None);
            context.ChangeTracker.Clear();
            var current = await GetGroupAsync(groupId, CancellationToken.None)
                ?? throw new DomainNotFoundException("Music import review group was not found.");
            throw new MusicImportReviewConflictException(current);
        }
        catch
        {
            if (transaction != null) await transaction.RollbackAsync(CancellationToken.None);
            throw;
        }
    }

    public async Task<MusicImportBulkDecisionResult> BulkDecideAsync(
        Guid batchId,
        Guid actingUserId,
        MusicImportBulkDecisionRequest request,
        CancellationToken cancellationToken = default)
    {
        EnsureManagedMode();
        if (actingUserId == Guid.Empty)
            throw new DomainValidationException("需要管理员确认");
        var create = request.Strategy == "createAllConflictFree";
        if (!create && request.Strategy != "skipExactDuplicates")
            throw new DomainValidationException("未知批量复核策略");
        if (!create && request.ApplyIfConflictFree)
            throw new DomainValidationException("快速入库仅支持无冲突新曲");

        await using var transaction = await BeginTransactionIfRelationalAsync(cancellationToken);
        var batch = await context.MusicImportBatches.SingleOrDefaultAsync(
            candidate => candidate.Id == batchId, cancellationToken)
            ?? throw new DomainNotFoundException("导入任务不存在");
        if (batch.Status != MusicImportBatchStatus.AwaitingReview)
            throw new DomainConflictException("批次当前无法复核");

        // Lightweight read pass avoids loading FingerprintPayload / StagedSidecarLyrics blobs into memory.
        var summaries = await context.MusicImportReviewGroups
            .AsNoTracking()
            .Where(group => group.BatchId == batchId)
            .OrderBy(group => group.Id)
            .Select(group => new
            {
                group.Id,
                group.Status,
                group.ExistingTrackId,
                group.MatchKind,
                ExistingHash = group.ExistingTrack != null ? group.ExistingTrack.ContentSha256 : null,
                Items = group.Items.Select(item => new { item.Id, item.ContentSha256 }).ToList()
            })
            .ToListAsync(cancellationToken);

        var conflicts = new List<MusicImportBulkGroupIssue>();
        var targetIds = new List<Guid>();
        var pendingGroupCount = 0;
        foreach (var group in summaries)
        {
            if (group.Status != MusicImportReviewStatus.Applied)
                pendingGroupCount++;
            if (group.Status is not (MusicImportReviewStatus.Open or MusicImportReviewStatus.Deferred))
                continue;

            var eligible = create
                ? group.ExistingTrackId == null && group.MatchKind == MusicImportMatchKind.None &&
                  group.Items.Count == 1
                : group.MatchKind == MusicImportMatchKind.ExactSha256 &&
                  group.ExistingHash is { Length: 32 } existingHash &&
                  group.Items.Count > 0 &&
                  group.Items.All(item => item.ContentSha256?.SequenceEqual(existingHash) == true);
            if (eligible) targetIds.Add(group.Id);
            else conflicts.Add(new(group.Id, create
                ? "匹配现有曲目或有多个候选，请人工复核"
                : "候选与当前曲目的 SHA-256 未全部一致"));
        }

        if (request.ApplyIfConflictFree &&
            (targetIds.Count == 0 || targetIds.Count != pendingGroupCount ||
             await context.MusicImportItems.AnyAsync(item => item.BatchId == batchId &&
                 (item.ReviewGroupId == null || item.Status == MusicImportItemStatus.Failed), cancellationToken)))
        {
            throw new DomainConflictException("快速入库需要所有文件分析成功且均为未确认的无冲突新曲");
        }

        var kind = create ? MusicImportDecisionKind.CreateTrack : MusicImportDecisionKind.Skip;
        try
        {
            const int chunkSize = 100;
            foreach (var chunk in targetIds.Chunk(chunkSize))
            {
                var trackedGroups = await context.MusicImportReviewGroups
                    .Include(group => group.Items)
                    .Include(group => group.ExistingTrack)
                    .AsSplitQuery()
                    .Where(group => chunk.Contains(group.Id))
                    .ToListAsync(cancellationToken);
                foreach (var group in trackedGroups)
                {
                    var selected = group.Items.Select(item => item.Id).ToArray();
                    ValidateDecision(group, kind, selected);
                    ApplyDecision(group, kind, selected, actingUserId);
                    if (request.ApplyIfConflictFree) group.Status = MusicImportReviewStatus.Locked;
                }
                await context.SaveChangesAsync(cancellationToken);
                if (targetIds.Count > chunkSize)
                {
                    foreach (var group in trackedGroups)
                    {
                        foreach (var item in group.Items)
                            context.Entry(item).State = EntityState.Detached;
                        if (group.ExistingTrack != null)
                            context.Entry(group.ExistingTrack).State = EntityState.Detached;
                        context.Entry(group).State = EntityState.Detached;
                    }
                }
            }

            if (request.ApplyIfConflictFree)
            {
                MusicImportStateMachine.EnsureTransition(batch.Status, MusicImportBatchStatus.ReadyToApply);
                batch.Status = MusicImportBatchStatus.ReadyToApply;
                await context.SaveChangesAsync(cancellationToken);
            }
            else if (targetIds.Count != 0)
            {
                // Fence the bulk operation against concurrent batch state transitions.
                context.Entry(batch).Property(item => item.Version).IsModified = true;
                await context.SaveChangesAsync(cancellationToken);
            }

            if (transaction != null) await transaction.CommitAsync(cancellationToken);
        }
        catch (DbUpdateConcurrencyException)
        {
            if (transaction != null) await transaction.RollbackAsync(CancellationToken.None);
            context.ChangeTracker.Clear();
            return new(0, 0, summaries.Count, targetIds.Count, false, conflicts,
                targetIds.Select(groupId => new MusicImportBulkGroupIssue(
                    groupId, "批量保存时审核状态发生变化，本次改动已回滚")).ToArray());
        }

        return new(create ? targetIds.Count : 0, create ? 0 : targetIds.Count,
            summaries.Count - targetIds.Count, 0, request.ApplyIfConflictFree, conflicts, []);
    }

    internal static bool IsExactDuplicate(MusicImportReviewGroup group) =>
        group.MatchKind == MusicImportMatchKind.ExactSha256 &&
        group.ExistingTrack?.ContentSha256 is { Length: 32 } existingHash &&
        group.Items.Count > 0 &&
        group.Items.All(item => item.ContentSha256?.SequenceEqual(existingHash) == true);

    public async Task<MusicImportReviewBatchStateDto> LockBatchAsync(
        Guid batchId,
        Guid actingUserId,
        MusicImportLockRequest request,
        CancellationToken cancellationToken = default)
    {
        EnsureManagedMode();
        ArgumentNullException.ThrowIfNull(request);
        if (actingUserId == Guid.Empty)
            throw new DomainValidationException("An acting administrator is required.", nameof(actingUserId));

        await using var transaction = await BeginTransactionIfRelationalAsync(cancellationToken);
        try
        {
            var batch = await context.MusicImportBatches
                .Include(candidate => candidate.ReviewGroups)
                .SingleOrDefaultAsync(candidate => candidate.Id == batchId, cancellationToken)
                ?? throw new DomainNotFoundException("Music import batch was not found.");
            if (batch.Status != MusicImportBatchStatus.AwaitingReview)
                throw new DomainConflictException("Batch must be awaiting review.");

            var supplied = (request.Groups ?? []).ToLookup(item => item.GroupId);
            if (supplied.Count != batch.ReviewGroups.Count ||
                batch.ReviewGroups.Any(group => supplied[group.Id].Count() != 1))
            {
                throw new DomainValidationException(
                    "The apply confirmation must include every advertised review group exactly once.",
                    nameof(request));
            }
            if (!MusicImportStateMachine.CanPrepareForApply(batch.ReviewGroups.ToArray()))
                throw new DomainConflictException("Every review group must be explicitly confirmed.");

            foreach (var group in batch.ReviewGroups)
            {
                var expected = supplied[group.Id].Single().ExpectedVersion;
                if (group.Version != expected)
                {
                    context.ChangeTracker.Clear();
                    var current = await GetGroupAsync(group.Id, cancellationToken)
                        ?? throw new DomainNotFoundException("Music import review group was not found.");
                    throw new MusicImportReviewConflictException(current);
                }
                if (group.Status == MusicImportReviewStatus.Confirmed)
                {
                    group.Status = MusicImportReviewStatus.Locked;
                    group.ApplyErrorCode = null;
                    group.ApplyErrorMessage = null;
                }
            }

            MusicImportStateMachine.EnsureTransition(
                batch.Status,
                MusicImportBatchStatus.ReadyToApply);
            batch.Status = MusicImportBatchStatus.ReadyToApply;
            await context.SaveChangesAsync(cancellationToken);
            if (transaction != null) await transaction.CommitAsync(cancellationToken);
            return new MusicImportReviewBatchStateDto(
                batch.Id,
                ContractName(batch.Status),
                batch.Version);
        }
        catch (DbUpdateConcurrencyException exception)
        {
            if (transaction != null) await transaction.RollbackAsync(CancellationToken.None);
            context.ChangeTracker.Clear();
            throw new DomainConflictException(
                "Review batch or review group changed concurrently; refresh and retry.",
                exception);
        }
        catch
        {
            if (transaction != null) await transaction.RollbackAsync(CancellationToken.None);
            throw;
        }
    }

    private IQueryable<MusicImportReviewGroup> GroupQuery(bool tracking)
    {
        IQueryable<MusicImportReviewGroup> query = context.MusicImportReviewGroups
            .AsSplitQuery()
            .Include(group => group.Items)
            .Include(group => group.ExistingTrack)
            .Include(group => group.AudioRevisions)
                .ThenInclude(revision => revision.StorageDeletionJob);
        return tracking ? query : query.AsNoTracking();
    }

    private static void ValidateDecision(
        MusicImportReviewGroup group,
        MusicImportDecisionKind kind,
        Guid[] selectedIds)
    {
        if (selectedIds.Length == 0)
            throw new DomainValidationException("Every decision requires explicit candidate IDs.");
        var itemIds = group.Items.Select(item => item.Id).ToHashSet();
        if (selectedIds.Any(id => !itemIds.Contains(id)))
            throw new DomainValidationException("A selected candidate does not belong to this review group.");
        if (kind == MusicImportDecisionKind.CreateTrack &&
            group.MatchKind == MusicImportMatchKind.ExactSha256 &&
            group.ExistingTrackId != null)
        {
            throw new DomainValidationException(
                "An exact byte-identical Track already exists; skip, keep existing, or replace it instead of creating a duplicate.");
        }

        if (kind == MusicImportDecisionKind.TreatAsSeparateRecording)
        {
            if (group.MatchKind == MusicImportMatchKind.ExactSha256)
            {
                throw new DomainValidationException(
                    "Byte-identical candidates cannot be treated as separate recordings.");
            }
            var seenHashes = new HashSet<string>(StringComparer.Ordinal);
            if (group.ExistingTrack?.ContentSha256 is { Length: 32 } existingHash)
                seenHashes.Add(Convert.ToHexString(existingHash));
            foreach (var item in group.Items)
            {
                if (item.ContentSha256 is { Length: 32 } itemHash &&
                    !seenHashes.Add(Convert.ToHexString(itemHash)))
                {
                    throw new DomainValidationException(
                        "Byte-identical candidates cannot be treated as separate recordings.");
                }
            }
        }

        if (kind == MusicImportDecisionKind.Skip && !IsExactDuplicate(group))
            throw new DomainValidationException("仅可跳过与当前曲目完全相同的文件");

        var requiresExisting = kind is
            MusicImportDecisionKind.ReplaceExistingTrack or
            MusicImportDecisionKind.KeepExistingTrack or
            MusicImportDecisionKind.RejectDuplicate;
        if (requiresExisting && group.ExistingTrackId == null)
            throw new DomainValidationException("This decision requires a matched existing Track.");

        if (kind is MusicImportDecisionKind.CreateTrack or
            MusicImportDecisionKind.ReplaceExistingTrack)
        {
            if (selectedIds.Length != 1)
                throw new DomainValidationException("This decision requires exactly one selected candidate.");
            return;
        }

        if (selectedIds.Length != itemIds.Count || itemIds.Any(id => !selectedIds.Contains(id)))
            throw new DomainValidationException("This decision must explicitly include every candidate.");
    }

    private static void ApplyDecision(
        MusicImportReviewGroup group,
        MusicImportDecisionKind kind,
        IReadOnlyCollection<Guid> selectedIds,
        Guid actingUserId)
    {
        foreach (var item in group.Items)
        {
            var selected = selectedIds.Contains(item.Id);
            item.Decision = kind switch
            {
                MusicImportDecisionKind.CreateTrack when selected => MusicImportDecisionKind.CreateTrack,
                MusicImportDecisionKind.ReplaceExistingTrack when selected => MusicImportDecisionKind.ReplaceExistingTrack,
                MusicImportDecisionKind.CreateTrack or MusicImportDecisionKind.ReplaceExistingTrack =>
                    MusicImportDecisionKind.RejectDuplicate,
                _ => kind
            };
            item.DecisionTrackId = kind is
                MusicImportDecisionKind.ReplaceExistingTrack or
                MusicImportDecisionKind.KeepExistingTrack or
                MusicImportDecisionKind.Skip or
                MusicImportDecisionKind.RejectDuplicate
                    ? group.ExistingTrackId
                    : null;
            item.Stage = MusicImportItemStage.AwaitingReview;
        }
        group.Status = kind == MusicImportDecisionKind.Defer
            ? MusicImportReviewStatus.Deferred
            : MusicImportReviewStatus.Confirmed;
        group.ConfirmedByUserId = actingUserId;
        group.ConfirmedAt = DateTime.UtcNow;
        group.ExpectedReplacementAudioVersion =
            kind == MusicImportDecisionKind.ReplaceExistingTrack && group.ExistingTrack is { } target
                ? TrackAudioVersion.Create(target) : null;
        group.ApplyErrorCode = null;
        group.ApplyErrorMessage = null;
    }

    private async Task<IDbContextTransaction?> BeginTransactionIfRelationalAsync(
        CancellationToken cancellationToken) =>
        context.Database.IsRelational()
            ? await context.Database.BeginTransactionAsync(cancellationToken)
            : null;

    private static MusicImportReviewGroupDto ToDto(MusicImportReviewGroup group)
    {
        var decision = ResolveDecision(group.Items);
        var selectedIds = decision is MusicImportDecisionKind.CreateTrack or
            MusicImportDecisionKind.ReplaceExistingTrack
                ? group.Items
                    .Where(item => item.Decision == decision)
                    .Select(item => item.Id)
                    .Order()
                    .ToArray()
                : decision.HasValue
                    ? group.Items.Select(item => item.Id).Order().ToArray()
                    : [];
        var cleanup = group.AudioRevisions
            .OrderByDescending(revision => revision.CreatedAt)
            .ThenByDescending(revision => revision.Id)
            .FirstOrDefault();
        var cleanupFailed = cleanup?.CleanupStatus == TrackAudioRevisionCleanupStatus.Failed;

        return new MusicImportReviewGroupDto(
            group.Id,
            group.BatchId,
            ContractName(group.Status),
            ContractName(group.MatchKind),
            MatchExplanation(group),
            group.Version,
            group.ExistingTrackId,
            group.ExistingTrack == null ? null : new MusicImportExistingTrackDto(
                group.ExistingTrack.Id,
                group.ExistingTrack.Title,
                group.ExistingTrack.OriginalFileName,
                group.ExistingTrack.Codec,
                group.ExistingTrack.Container,
                group.ExistingTrack.IsLossless,
                group.ExistingTrack.SampleRateHz,
                group.ExistingTrack.BitDepth,
                group.ExistingTrack.Channels,
                group.ExistingTrack.BitRateKbps,
                group.ExistingTrack.FileSizeBytes,
                group.ExistingTrack.ExactDurationMilliseconds,
                TrackAudioVersion.Create(group.ExistingTrack)),
            group.RecommendedItemId,
            group.RecommendationExplanation,
            group.FingerprintVersion,
            group.FingerprintAlgorithm,
            group.OverallSimilarity,
            group.MinimumSegmentSimilarity,
            group.CoverageFraction,
            group.AlignmentOffsetFrames,
            group.ConfirmedByUserId,
            group.ConfirmedAt,
            decision.HasValue ? ContractName(decision.Value) : null,
            selectedIds,
            group.ApplyErrorCode,
            group.ApplyErrorMessage,
            cleanup == null ? null : ContractName(cleanup.CleanupStatus),
            cleanupFailed ? "STORAGE_CLEANUP_FAILED" : null,
            cleanupFailed ? cleanup?.StorageDeletionJob?.LastError : null,
            group.Items
                .OrderBy(item => item.RelativePath)
                .ThenBy(item => item.Id)
                .Select(item =>
                {
                    var previewAvailable =
                        item.SourceKind == MusicImportSourceKind.MountedDirectory ||
                        !string.IsNullOrWhiteSpace(item.SourceReference);
                    return new MusicImportReviewCandidateDto(
                        item.Id,
                        item.Version,
                        item.RelativePath,
                        item.SourceKind == MusicImportSourceKind.BrowserStaging
                            ? $"browser-upload/{item.OriginalFileName}"
                            : item.RelativePath,
                        item.OriginalFileName,
                        ContractName(item.SourceKind),
                        item.ExtractedTitle,
                        item.ExtractedArtist,
                        item.ExtractedAlbum,
                        item.Codec,
                        item.Container,
                        item.IsLossless,
                        item.SampleRateHz,
                        item.BitDepth,
                        item.Channels,
                        item.BitRateKbps,
                        item.SizeBytes,
                        item.ExactDurationMilliseconds,
                        item.Decision.HasValue ? ContractName(item.Decision.Value) : null,
                        item.DecisionTrackId,
                        previewAvailable,
                        previewAvailable
                            ? $"/api/admin/music-imports/items/{item.Id}/preview"
                            : null);
                })
                .ToArray());
    }

    private static MusicImportDecisionKind? ResolveDecision(
        IEnumerable<MusicImportItem> items)
    {
        var decisions = items
            .Where(item => item.Decision.HasValue)
            .Select(item => item.Decision!.Value)
            .Distinct()
            .ToArray();
        if (decisions.Contains(MusicImportDecisionKind.CreateTrack))
            return MusicImportDecisionKind.CreateTrack;
        if (decisions.Contains(MusicImportDecisionKind.ReplaceExistingTrack))
            return MusicImportDecisionKind.ReplaceExistingTrack;
        return decisions.Length == 1 ? decisions[0] : null;
    }

    private async Task<MusicImportReviewGroupDto[]> ProjectGroupDtosAsync(
        IReadOnlyList<Guid> groupIds,
        CancellationToken cancellationToken)
    {
        if (groupIds.Count == 0)
            return [];

        // Project only display/review columns so large FingerprintPayload and StagedSidecarLyrics blobs are never fetched.
        var rows = await context.MusicImportReviewGroups
            .AsNoTracking()
            .AsSplitQuery()
            .Where(group => groupIds.Contains(group.Id))
            .Select(group => new
            {
                group.Id,
                group.BatchId,
                group.Status,
                group.MatchKind,
                group.Version,
                group.ExistingTrackId,
                ExistingTrack = group.ExistingTrack == null ? null : new
                {
                    group.ExistingTrack.Id,
                    group.ExistingTrack.Title,
                    group.ExistingTrack.OriginalFileName,
                    group.ExistingTrack.Codec,
                    group.ExistingTrack.Container,
                    group.ExistingTrack.IsLossless,
                    group.ExistingTrack.SampleRateHz,
                    group.ExistingTrack.BitDepth,
                    group.ExistingTrack.Channels,
                    group.ExistingTrack.BitRateKbps,
                    group.ExistingTrack.FileSizeBytes,
                    group.ExistingTrack.ExactDurationMilliseconds,
                    group.ExistingTrack.ContentSha256,
                    group.ExistingTrack.FilePath,
                    group.ExistingTrack.ExternalFileModifiedAt
                },
                group.RecommendedItemId,
                group.RecommendationExplanation,
                group.FingerprintVersion,
                group.FingerprintAlgorithm,
                group.OverallSimilarity,
                group.MinimumSegmentSimilarity,
                group.CoverageFraction,
                group.AlignmentOffsetFrames,
                group.ConfirmedByUserId,
                group.ConfirmedAt,
                group.ApplyErrorCode,
                group.ApplyErrorMessage,
                LatestRevision = group.AudioRevisions
                    .OrderByDescending(revision => revision.CreatedAt)
                    .ThenByDescending(revision => revision.Id)
                    .Select(revision => new
                    {
                        revision.CleanupStatus,
                        LastError = revision.StorageDeletionJob != null ? revision.StorageDeletionJob.LastError : null
                    })
                    .FirstOrDefault(),
                Items = group.Items
                    .OrderBy(item => item.RelativePath)
                    .ThenBy(item => item.Id)
                    .Select(item => new
                    {
                        item.Id,
                        item.Version,
                        item.RelativePath,
                        item.OriginalFileName,
                        item.SourceKind,
                        item.SourceReference,
                        item.ExtractedTitle,
                        item.ExtractedArtist,
                        item.ExtractedAlbum,
                        item.Codec,
                        item.Container,
                        item.IsLossless,
                        item.SampleRateHz,
                        item.BitDepth,
                        item.Channels,
                        item.BitRateKbps,
                        item.SizeBytes,
                        item.ExactDurationMilliseconds,
                        item.Decision,
                        item.DecisionTrackId
                    })
                    .ToList()
            })
            .ToListAsync(cancellationToken);

        var orderMap = groupIds
            .Select((id, index) => (id, index))
            .ToDictionary(pair => pair.id, pair => pair.index);
        return rows
            .OrderBy(row => orderMap.GetValueOrDefault(row.Id, int.MaxValue))
            .Select(row =>
            {
                var decisions = row.Items
                    .Where(item => item.Decision.HasValue)
                    .Select(item => item.Decision!.Value)
                    .Distinct()
                    .ToArray();
                MusicImportDecisionKind? decision = decisions.Contains(MusicImportDecisionKind.CreateTrack)
                    ? MusicImportDecisionKind.CreateTrack
                    : decisions.Contains(MusicImportDecisionKind.ReplaceExistingTrack)
                        ? MusicImportDecisionKind.ReplaceExistingTrack
                        : decisions.Length == 1 ? decisions[0] : null;
                var selectedIds = decision is MusicImportDecisionKind.CreateTrack or
                    MusicImportDecisionKind.ReplaceExistingTrack
                        ? row.Items
                            .Where(item => item.Decision == decision)
                            .Select(item => item.Id)
                            .Order()
                            .ToArray()
                        : decision.HasValue
                            ? row.Items.Select(item => item.Id).Order().ToArray()
                            : [];
                var cleanup = row.LatestRevision;
                var cleanupFailed = cleanup?.CleanupStatus == TrackAudioRevisionCleanupStatus.Failed;

                return new MusicImportReviewGroupDto(
                    row.Id,
                    row.BatchId,
                    ContractName(row.Status),
                    ContractName(row.MatchKind),
                    MatchExplanation(row.MatchKind, row.OverallSimilarity),
                    row.Version,
                    row.ExistingTrackId,
                    row.ExistingTrack == null ? null : new MusicImportExistingTrackDto(
                        row.ExistingTrack.Id,
                        row.ExistingTrack.Title,
                        row.ExistingTrack.OriginalFileName,
                        row.ExistingTrack.Codec,
                        row.ExistingTrack.Container,
                        row.ExistingTrack.IsLossless,
                        row.ExistingTrack.SampleRateHz,
                        row.ExistingTrack.BitDepth,
                        row.ExistingTrack.Channels,
                        row.ExistingTrack.BitRateKbps,
                        row.ExistingTrack.FileSizeBytes,
                        row.ExistingTrack.ExactDurationMilliseconds,
                        TrackAudioVersion.Create(
                            row.ExistingTrack.ContentSha256,
                            row.ExistingTrack.FilePath,
                            row.ExistingTrack.FileSizeBytes,
                            row.ExistingTrack.ExternalFileModifiedAt)),
                    row.RecommendedItemId,
                    row.RecommendationExplanation,
                    row.FingerprintVersion,
                    row.FingerprintAlgorithm,
                    row.OverallSimilarity,
                    row.MinimumSegmentSimilarity,
                    row.CoverageFraction,
                    row.AlignmentOffsetFrames,
                    row.ConfirmedByUserId,
                    row.ConfirmedAt,
                    decision.HasValue ? ContractName(decision.Value) : null,
                    selectedIds,
                    row.ApplyErrorCode,
                    row.ApplyErrorMessage,
                    cleanup == null ? null : ContractName(cleanup.CleanupStatus),
                    cleanupFailed ? "STORAGE_CLEANUP_FAILED" : null,
                    cleanupFailed ? cleanup?.LastError : null,
                    row.Items
                        .Select(item =>
                        {
                            var previewAvailable =
                                item.SourceKind == MusicImportSourceKind.MountedDirectory ||
                                !string.IsNullOrWhiteSpace(item.SourceReference);
                            return new MusicImportReviewCandidateDto(
                                item.Id,
                                item.Version,
                                item.RelativePath,
                                item.SourceKind == MusicImportSourceKind.BrowserStaging
                                    ? $"browser-upload/{item.OriginalFileName}"
                                    : item.RelativePath,
                                item.OriginalFileName,
                                ContractName(item.SourceKind),
                                item.ExtractedTitle,
                                item.ExtractedArtist,
                                item.ExtractedAlbum,
                                item.Codec,
                                item.Container,
                                item.IsLossless,
                                item.SampleRateHz,
                                item.BitDepth,
                                item.Channels,
                                item.BitRateKbps,
                                item.SizeBytes,
                                item.ExactDurationMilliseconds,
                                item.Decision.HasValue ? ContractName(item.Decision.Value) : null,
                                item.DecisionTrackId,
                                previewAvailable,
                                previewAvailable
                                    ? $"/api/admin/music-imports/items/{item.Id}/preview"
                                    : null);
                        })
                        .ToArray());
            })
            .ToArray();
    }

    private static string MatchExplanation(MusicImportReviewGroup group) =>
        MatchExplanation(group.MatchKind, group.OverallSimilarity);

    private static string MatchExplanation(MusicImportMatchKind matchKind, double? overallSimilarity) =>
        matchKind switch
        {
            MusicImportMatchKind.ExactSha256 => "文件内容 SHA-256 完全一致",
            MusicImportMatchKind.AcousticFingerprint when overallSimilarity.HasValue =>
                $"声学指纹相似度 {overallSimilarity.Value:P1}",
            MusicImportMatchKind.AcousticFingerprint => "声学指纹相似",
            MusicImportMatchKind.UserSeparated => "管理员已确认作为不同录音处理",
            _ => "未发现确定的重复匹配"
        };

    private static void ValidatePage(int page, int pageSize)
    {
        PaginationPolicy.Validate(page, pageSize);
    }

    private static int TotalPages(int totalCount, int pageSize) =>
        totalCount == 0 ? 0 : (int)Math.Ceiling(totalCount / (double)pageSize);

    private static bool TryParseContractName<TEnum>(string value, out TEnum parsed)
        where TEnum : struct, Enum
    {
        parsed = default;
        return !string.IsNullOrWhiteSpace(value) &&
            !int.TryParse(value, out _) &&
            Enum.TryParse(value, ignoreCase: true, out parsed) &&
            Enum.IsDefined(parsed);
    }

    private static string ContractName<TEnum>(TEnum value)
        where TEnum : struct, Enum
    {
        var name = value.ToString();
        return name.Length == 0 ? name : char.ToLowerInvariant(name[0]) + name[1..];
    }
}
