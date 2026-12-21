using Follow.Core.Entities;
using Follow.Core.Models;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Infrastructure.Options;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace Follow.Infrastructure.Services;

/// <summary>
/// Creates review candidates only. It never persists a decision, Track, or media object.
/// </summary>
public sealed class MusicImportGroupingService
{
    private const int CandidatePageSize = 200;
    private readonly FollowDbContext _context;
    private readonly AudioFingerprintOptions _options;

    public MusicImportGroupingService(
        FollowDbContext context,
        IOptions<AudioFingerprintOptions> options)
    {
        _context = context;
        _options = options.Value;
    }

    public async Task GroupBatchAsync(
        Guid batchId,
        CancellationToken cancellationToken = default)
    {
        var batchStatus = await _context.MusicImportBatches
            .AsNoTracking()
            .Where(candidate => candidate.Id == batchId)
            .Select(candidate => (MusicImportBatchStatus?)candidate.Status)
            .SingleOrDefaultAsync(cancellationToken)
            ?? throw new KeyNotFoundException("Music import batch was not found.");
        if (batchStatus == MusicImportBatchStatus.AwaitingReview)
            return;
        if (batchStatus != MusicImportBatchStatus.Grouping)
            throw new InvalidOperationException("Batch must be in the grouping phase.");

        var unfinished = await _context.MusicImportItems
            .AsNoTracking()
            .AnyAsync(
                item => item.BatchId == batchId &&
                    (item.Status == MusicImportItemStatus.Pending ||
                     item.Status == MusicImportItemStatus.Processing) &&
                    item.Stage != MusicImportItemStage.Analyzed &&
                    item.Stage != MusicImportItemStage.Grouped &&
                    item.Stage != MusicImportItemStage.AwaitingReview,
                cancellationToken);
        if (unfinished)
            throw new InvalidOperationException("Every eligible item must finish analysis before grouping.");

        var processedAnchors = 0;
        while (true)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (processedAnchors > 0 && processedAnchors % 20 == 0)
            {
                var currentStatus = await _context.MusicImportBatches
                    .AsNoTracking()
                    .Where(candidate => candidate.Id == batchId)
                    .Select(candidate => candidate.Status)
                    .SingleOrDefaultAsync(cancellationToken);
                if (currentStatus != MusicImportBatchStatus.Grouping)
                    return;
            }
            var anchor = await _context.MusicImportItems
                .AsNoTracking()
                .Where(item => item.BatchId == batchId &&
                    item.Status != MusicImportItemStatus.Failed &&
                    item.Stage == MusicImportItemStage.Analyzed &&
                    item.ReviewGroupId == null)
                .OrderBy(item => item.RelativePath)
                .ThenBy(item => item.Id)
                .Select(item => new AnchorCandidate(
                    item.Id,
                    item.ContentSha256,
                    item.ExactDurationMilliseconds,
                    item.FingerprintAlgorithm,
                    item.FingerprintVersion,
                    item.FingerprintPayload,
                    item.FingerprintFrameCount,
                    item.FingerprintDurationMilliseconds))
                .FirstOrDefaultAsync(cancellationToken);
            if (anchor == null) break;
            await CreateGroupAsync(batchId, anchor, cancellationToken);
            processedAnchors++;
            _context.ChangeTracker.Clear();
        }

        var batch = await _context.MusicImportBatches
            .SingleAsync(candidate => candidate.Id == batchId, cancellationToken);
        if (batch.Status != MusicImportBatchStatus.Grouping)
            return;
        var hasGroups = await _context.MusicImportReviewGroups
            .AsNoTracking()
            .AnyAsync(group => group.BatchId == batchId, cancellationToken);
        if (!hasGroups)
        {
            var hasFailures = await _context.MusicImportItems
                .AsNoTracking()
                .AnyAsync(item => item.BatchId == batchId && item.Status == MusicImportItemStatus.Failed, cancellationToken);
            var terminalStatus = hasFailures
                ? MusicImportBatchStatus.CompletedWithErrors
                : MusicImportBatchStatus.Completed;
            MusicImportStateMachine.EnsureTransition(batch.Status, terminalStatus);
            batch.Status = terminalStatus;
            batch.CompletedAt = DateTime.UtcNow;
            await _context.SaveChangesAsync(cancellationToken);
            return;
        }
        MusicImportStateMachine.EnsureTransition(
            batch.Status,
            MusicImportBatchStatus.AwaitingReview);
        batch.Status = MusicImportBatchStatus.AwaitingReview;
        await _context.SaveChangesAsync(cancellationToken);
    }

    private async Task CreateGroupAsync(
        Guid batchId,
        AnchorCandidate anchor,
        CancellationToken cancellationToken)
    {
        var matchedMemberIds = new List<Guid> { anchor.Id };
        Guid? existingTrackId = null;
        var matchKind = MusicImportMatchKind.None;
        AudioFingerprintStructuralMatch? structuralMatch = null;

        var hasExactInBatch = false;
        if (anchor.ContentSha256 is { Length: 32 } hash)
        {
            existingTrackId = await _context.Tracks
                .AsNoTracking()
                .Where(track => track.AudioStorageKind == AudioStorageKind.ManagedObject &&
                    track.ContentSha256 != null &&
                    track.ContentSha256.SequenceEqual(hash))
                .OrderBy(track => track.CreatedAt)
                .Select(track => (Guid?)track.Id)
                .FirstOrDefaultAsync(cancellationToken);

            var exactMemberCount = 0;
            while (true)
            {
                var exactPage = await _context.MusicImportItems
                    .AsNoTracking()
                    .Where(item => item.BatchId == batchId &&
                        item.Id != anchor.Id &&
                        item.ReviewGroupId == null &&
                        item.Stage == MusicImportItemStage.Analyzed &&
                        item.ContentSha256 != null &&
                        item.ContentSha256.SequenceEqual(hash))
                    .OrderBy(item => item.RelativePath)
                    .ThenBy(item => item.Id)
                    .Skip(exactMemberCount)
                    .Take(CandidatePageSize)
                    .Select(item => item.Id)
                    .ToListAsync(cancellationToken);
                matchedMemberIds.AddRange(exactPage);
                exactMemberCount += exactPage.Count;
                if (exactPage.Count < CandidatePageSize) break;
            }
            hasExactInBatch = exactMemberCount > 0;
            if (existingTrackId.HasValue || hasExactInBatch)
                matchKind = MusicImportMatchKind.ExactSha256;
        }

        if ((matchKind == MusicImportMatchKind.None || (!existingTrackId.HasValue && hasExactInBatch)) &&
            TryReadFingerprint(
                anchor.FingerprintAlgorithm,
                anchor.FingerprintVersion,
                anchor.FingerprintPayload,
                anchor.FingerprintFrameCount,
                anchor.FingerprintDurationMilliseconds,
                out var anchorFingerprint))
        {
            var structuralOptions = _options.ToStructuralOptions();
            var hasDurationFilter = anchor.ExactDurationMilliseconds is > 0;
            var anchorDurationMs = anchor.ExactDurationMilliseconds ?? 0L;
            var toleranceMs = _options.MaximumDurationDifferenceSeconds * 1000L;
            var minDurationMs = Math.Max(0L, anchorDurationMs - toleranceMs);
            var maxDurationMs = anchorDurationMs + toleranceMs;

            var trackQuery = _context.Tracks
                .AsNoTracking()
                .Where(track => track.AudioStorageKind == AudioStorageKind.ManagedObject &&
                    track.FingerprintVersion == anchor.FingerprintVersion &&
                    track.FingerprintAlgorithm == anchor.FingerprintAlgorithm &&
                    track.FingerprintPayload != null &&
                    track.FingerprintFrameCount != null &&
                    track.FingerprintDurationMilliseconds != null);
            if (hasDurationFilter)
            {
                trackQuery = trackQuery.Where(track =>
                    track.ExactDurationMilliseconds == null ||
                    track.ExactDurationMilliseconds == 0 ||
                    (track.ExactDurationMilliseconds >= minDurationMs &&
                     track.ExactDurationMilliseconds <= maxDurationMs));
            }

            var trackOffset = 0;
            while (existingTrackId == null)
            {
                cancellationToken.ThrowIfCancellationRequested();
                var compatibleTracks = await trackQuery
                    .OrderBy(track => track.CreatedAt)
                    .ThenBy(track => track.Id)
                    .Skip(trackOffset)
                    .Take(CandidatePageSize)
                    .Select(track => new FingerprintCandidate(
                        track.Id,
                        track.FingerprintAlgorithm,
                        track.FingerprintVersion,
                        track.FingerprintPayload,
                        track.FingerprintFrameCount,
                        track.FingerprintDurationMilliseconds))
                    .ToListAsync(cancellationToken);
                foreach (var track in compatibleTracks)
                {
                    if (!TryReadFingerprint(track, out var trackFingerprint)) continue;
                    var compared = AudioFingerprintStructuralSimilarity.CompareForGrouping(
                        anchorFingerprint,
                        trackFingerprint,
                        structuralOptions);
                    if (compared.Match.Disposition != AudioFingerprintMatchDisposition.Match) continue;
                    existingTrackId = track.Id;
                    structuralMatch = compared;
                    matchKind = MusicImportMatchKind.AcousticFingerprint;
                    break;
                }
                trackOffset += compatibleTracks.Count;
                if (compatibleTracks.Count < CandidatePageSize) break;
            }

            var alreadyMatched = matchedMemberIds.ToHashSet();
            var itemQuery = _context.MusicImportItems
                .AsNoTracking()
                .Where(item => item.BatchId == batchId &&
                    item.Id != anchor.Id &&
                    item.ReviewGroupId == null &&
                    item.Stage == MusicImportItemStage.Analyzed &&
                    item.FingerprintVersion == anchor.FingerprintVersion &&
                    item.FingerprintAlgorithm == anchor.FingerprintAlgorithm &&
                    item.FingerprintPayload != null &&
                    item.FingerprintFrameCount != null &&
                    item.FingerprintDurationMilliseconds != null);
            if (hasDurationFilter)
            {
                itemQuery = itemQuery.Where(item =>
                    item.ExactDurationMilliseconds == null ||
                    item.ExactDurationMilliseconds == 0 ||
                    (item.ExactDurationMilliseconds >= minDurationMs &&
                     item.ExactDurationMilliseconds <= maxDurationMs));
            }

            var itemOffset = 0;
            while (true)
            {
                cancellationToken.ThrowIfCancellationRequested();
                var compatibleItems = await itemQuery
                    .OrderBy(item => item.RelativePath)
                    .ThenBy(item => item.Id)
                    .Skip(itemOffset)
                    .Take(CandidatePageSize)
                    .Select(item => new FingerprintCandidate(
                        item.Id,
                        item.FingerprintAlgorithm,
                        item.FingerprintVersion,
                        item.FingerprintPayload,
                        item.FingerprintFrameCount,
                        item.FingerprintDurationMilliseconds))
                    .ToListAsync(cancellationToken);
                foreach (var candidate in compatibleItems)
                {
                    if (alreadyMatched.Contains(candidate.Id)) continue;
                    if (!TryReadFingerprint(candidate, out var candidateFingerprint)) continue;
                    var compared = AudioFingerprintStructuralSimilarity.CompareForGrouping(
                        anchorFingerprint,
                        candidateFingerprint,
                        structuralOptions);
                    if (compared.Match.Disposition != AudioFingerprintMatchDisposition.Match) continue;
                    matchedMemberIds.Add(candidate.Id);
                    alreadyMatched.Add(candidate.Id);
                    structuralMatch ??= compared;
                    matchKind = MusicImportMatchKind.AcousticFingerprint;
                }
                itemOffset += compatibleItems.Count;
                if (compatibleItems.Count < CandidatePageSize) break;
            }
        }

        var members = await _context.MusicImportItems
            .Where(item => matchedMemberIds.Contains(item.Id))
            .OrderBy(item => item.RelativePath)
            .ThenBy(item => item.Id)
            .ToListAsync(cancellationToken);

        var recommendation = MusicImportQualityRecommendation.Recommend(
            members.Select(ToRecommendationCandidate).ToArray());

        var group = new MusicImportReviewGroup
        {
            BatchId = batchId,
            Status = MusicImportReviewStatus.Open,
            MatchKind = matchKind,
            ExistingTrackId = existingTrackId,
            RecommendedItemId = recommendation.CandidateId,
            RecommendationExplanation = recommendation.Explanation,
            FingerprintVersion = anchor.FingerprintVersion,
            FingerprintAlgorithm = anchor.FingerprintAlgorithm,
            OverallSimilarity = structuralMatch?.Measurement.OverallSimilarity,
            MinimumSegmentSimilarity = structuralMatch?.Measurement.SegmentSimilarities.Min(),
            CoverageFraction = structuralMatch?.Measurement.CoverageFraction,
            AlignmentOffsetFrames = structuralMatch?.Measurement.OffsetFrames
        };

        _context.MusicImportReviewGroups.Add(group);
        foreach (var member in members)
        {
            member.ReviewGroupId = group.Id;
            member.Stage = MusicImportItemStage.Grouped;
        }

        await _context.SaveChangesAsync(cancellationToken);
    }

    private static MusicImportRecommendationCandidate ToRecommendationCandidate(
        MusicImportItem item) => new(
        item.Id,
        item.RelativePath,
        new AudioQualityFacts(
            item.Codec,
            item.Container,
            item.IsLossless,
            item.SampleRateHz,
            item.BitDepth,
            item.Channels,
            item.BitRateKbps,
            item.SizeBytes),
        MetadataCompleteness(item),
        item.SourceKind == MusicImportSourceKind.MountedDirectory ? 2 : 1);

    private static int MetadataCompleteness(MusicImportItem item) =>
        (string.IsNullOrWhiteSpace(item.ExtractedTitle) ? 0 : 1) +
        (string.IsNullOrWhiteSpace(item.ExtractedArtist) ? 0 : 1) +
        (string.IsNullOrWhiteSpace(item.ExtractedAlbum) ? 0 : 1);

    private static bool TryReadFingerprint(
        FingerprintCandidate candidate,
        out AudioFingerprint fingerprint) =>
        TryReadFingerprint(
            candidate.FingerprintAlgorithm,
            candidate.FingerprintVersion,
            candidate.FingerprintPayload,
            candidate.FingerprintFrameCount,
            candidate.FingerprintDurationMilliseconds,
            out fingerprint);

    private static bool TryReadFingerprint(
        int? algorithm,
        string? version,
        byte[]? payload,
        int? frameCount,
        long? durationMilliseconds,
        out AudioFingerprint fingerprint)
    {
        if (algorithm == null ||
            string.IsNullOrWhiteSpace(version) ||
            payload == null ||
            frameCount == null ||
            durationMilliseconds == null)
        {
            fingerprint = null!;
            return false;
        }
        fingerprint = new AudioFingerprint(
            algorithm.Value,
            version,
            TimeSpan.FromMilliseconds(durationMilliseconds.Value),
            AudioFingerprintPayloadCodec.Decode(payload, frameCount.Value));
        return true;
    }

    private sealed record AnchorCandidate(
        Guid Id,
        byte[]? ContentSha256,
        long? ExactDurationMilliseconds,
        int? FingerprintAlgorithm,
        string? FingerprintVersion,
        byte[]? FingerprintPayload,
        int? FingerprintFrameCount,
        long? FingerprintDurationMilliseconds);

    private sealed record FingerprintCandidate(
        Guid Id,
        int? FingerprintAlgorithm,
        string? FingerprintVersion,
        byte[]? FingerprintPayload,
        int? FingerprintFrameCount,
        long? FingerprintDurationMilliseconds);
}
