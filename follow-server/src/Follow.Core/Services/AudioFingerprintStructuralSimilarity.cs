using System.Numerics;
using Follow.Core.Models;
using Follow.Core.Options;

namespace Follow.Core.Services;

public static class AudioFingerprintStructuralSimilarity
{
    public static AudioFingerprintStructuralMatch Compare(
        AudioFingerprint left,
        AudioFingerprint right,
        AudioFingerprintStructuralOptions options)
    {
        ArgumentNullException.ThrowIfNull(left);
        ArgumentNullException.ThrowIfNull(right);
        ArgumentNullException.ThrowIfNull(options);
        ValidateOptions(options);

        var candidateMaximumOffset = left.Frames?.Count == right.Frames?.Count
            ? options.MaximumAlignmentOffsetFrames
            : options.MaximumCandidateAlignmentOffsetFrames;
        var candidate = AudioFingerprintSimilarity.Compare(
            left,
            right,
            new AudioFingerprintMatchOptions(
                options.CandidateSimilarityThreshold,
                0.3,
                TimeSpan.FromDays(1),
                candidateMaximumOffset));
        var measurement = Measure(left, right, options.SegmentCount, candidate);

        if (candidate.Disposition is AudioFingerprintMatchDisposition.Invalid or
            AudioFingerprintMatchDisposition.Incompatible)
        {
            return new AudioFingerprintStructuralMatch(candidate, measurement);
        }

        if (measurement.OverallSimilarity < options.CandidateSimilarityThreshold)
        {
            return Result(
                measurement,
                AudioFingerprintMatchDisposition.Different,
                "Overall fingerprint is below the candidate recall threshold.");
        }

        if (measurement.DurationDifference > options.MaximumDurationDifference)
        {
            return Result(
                measurement,
                AudioFingerprintMatchDisposition.Uncertain,
                "Candidate duration structure differs beyond the configured bound.");
        }

        if (measurement.CoverageFraction < options.MinimumCoverageFraction)
        {
            return Result(
                measurement,
                AudioFingerprintMatchDisposition.Uncertain,
                "Candidate fingerprint coverage is incomplete.");
        }

        if (Math.Abs(measurement.OffsetFrames) > options.MaximumAlignmentOffsetFrames)
        {
            return Result(
                measurement,
                AudioFingerprintMatchDisposition.Uncertain,
                "Candidate alignment offset changes the recording structure.");
        }

        var minimumSegment = measurement.SegmentSimilarities.Count == 0
            ? 0
            : measurement.SegmentSimilarities.Min();
        if (measurement.OverallSimilarity >= options.MatchSimilarityThreshold &&
            minimumSegment >= options.MinimumSegmentSimilarity)
        {
            return Result(
                measurement,
                AudioFingerprintMatchDisposition.Match,
                "Overall and segment fingerprints meet the calibrated structure thresholds.");
        }

        return Result(
            measurement,
            AudioFingerprintMatchDisposition.Different,
            "Candidate fingerprint does not preserve all segment structure.");
    }

    /// <summary>
    /// Fast exact-match evaluator for grouping: a structural Match can only occur when
    /// |offset| &lt;= MaximumAlignmentOffsetFrames and duration/coverage meet configured bounds,
    /// avoiding O(MaximumCandidateAlignmentOffsetFrames) scans on unrelated pairs.
    /// </summary>
    public static AudioFingerprintStructuralMatch CompareForGrouping(
        AudioFingerprint left,
        AudioFingerprint right,
        AudioFingerprintStructuralOptions options)
    {
        ArgumentNullException.ThrowIfNull(left);
        ArgumentNullException.ThrowIfNull(right);
        ArgumentNullException.ThrowIfNull(options);
        ValidateOptions(options);

        if (left.Frames == null || right.Frames == null ||
            left.Frames.Count == 0 || right.Frames.Count == 0 ||
            left.Algorithm != right.Algorithm ||
            !string.Equals(left.Version, right.Version, StringComparison.Ordinal))
        {
            return Compare(left, right, options);
        }

        var durationDiff = (left.SourceDuration - right.SourceDuration).Duration();
        if (durationDiff > options.MaximumDurationDifference)
        {
            return Result(
                new AudioFingerprintStructureMeasurement(0, [], 0, 0, 0, durationDiff),
                AudioFingerprintMatchDisposition.Uncertain,
                "Candidate duration structure differs beyond the configured bound.");
        }

        var maxFrames = Math.Max(left.Frames.Count, right.Frames.Count);
        var minFrames = Math.Min(left.Frames.Count, right.Frames.Count);
        if (maxFrames > 0 && minFrames / (double)maxFrames < options.MinimumCoverageFraction)
        {
            return Result(
                new AudioFingerprintStructureMeasurement(0, [], minFrames / (double)maxFrames, minFrames, 0, durationDiff),
                AudioFingerprintMatchDisposition.Uncertain,
                "Candidate fingerprint coverage is incomplete.");
        }

        var bounded = AudioFingerprintSimilarity.FindBestAlignmentBounded(
            left.Frames,
            right.Frames,
            options.MaximumAlignmentOffsetFrames,
            (int)Math.Ceiling(maxFrames * options.MinimumCoverageFraction));
        var candidate = new AudioFingerprintMatch(
            bounded.Similarity,
            bounded.OverlapFrames,
            bounded.OffsetFrames,
            bounded.Similarity >= options.MatchSimilarityThreshold
                ? AudioFingerprintMatchDisposition.Match
                : AudioFingerprintMatchDisposition.Different,
            "Bounded grouping alignment.");
        var measurement = Measure(left, right, options.SegmentCount, candidate);

        if (measurement.OverallSimilarity < options.MatchSimilarityThreshold ||
            measurement.CoverageFraction < options.MinimumCoverageFraction)
        {
            return Result(
                measurement,
                AudioFingerprintMatchDisposition.Different,
                "Candidate fingerprint does not meet structural match thresholds.");
        }

        var minimumSegment = measurement.SegmentSimilarities.Count == 0
            ? 0
            : measurement.SegmentSimilarities.Min();
        return minimumSegment >= options.MinimumSegmentSimilarity
            ? Result(
                measurement,
                AudioFingerprintMatchDisposition.Match,
                "Overall and segment fingerprints meet the calibrated structure thresholds.")
            : Result(
                measurement,
                AudioFingerprintMatchDisposition.Different,
                "Candidate fingerprint does not preserve all segment structure.");
    }

    private static AudioFingerprintStructureMeasurement Measure(
        AudioFingerprint left,
        AudioFingerprint right,
        int segmentCount,
        AudioFingerprintMatch candidate)
    {
        var segmentScores = new double[segmentCount];
        for (var segment = 0; segment < segmentCount; segment++)
        {
            segmentScores[segment] = SegmentSimilarity(
                left.Frames,
                right.Frames,
                segment,
                segmentCount,
                candidate.OffsetFrames);
        }

        var maximumFrames = Math.Max(left.Frames?.Count ?? 0, right.Frames?.Count ?? 0);
        var coverage = maximumFrames == 0
            ? 0
            : candidate.OverlapFrames / (double)maximumFrames;

        return new AudioFingerprintStructureMeasurement(
            candidate.Similarity,
            segmentScores,
            coverage,
            candidate.OverlapFrames,
            candidate.OffsetFrames,
            (left.SourceDuration - right.SourceDuration).Duration());
    }

    private static double SegmentSimilarity(
        IReadOnlyList<uint>? left,
        IReadOnlyList<uint>? right,
        int segment,
        int segmentCount,
        int offsetFrames)
    {
        if (left == null || right == null || left.Count == 0 || right.Count == 0)
            return 0;

        var alignedLeftStart = Math.Max(offsetFrames, 0);
        var alignedRightStart = Math.Max(-offsetFrames, 0);
        var overlap = Math.Min(left.Count - alignedLeftStart, right.Count - alignedRightStart);
        if (overlap <= 0)
            return 0;

        var segStart = overlap * segment / segmentCount;
        var segEnd = overlap * (segment + 1) / segmentCount;
        var samples = segEnd - segStart;
        if (samples <= 0)
            return 0;

        long differingBits = 0;
        for (var index = 0; index < samples; index++)
        {
            differingBits += BitOperations.PopCount(
                left[alignedLeftStart + segStart + index] ^
                right[alignedRightStart + segStart + index]);
        }

        return 1d - differingBits / (samples * 32d);
    }

    private static AudioFingerprintStructuralMatch Result(
        AudioFingerprintStructureMeasurement measurement,
        AudioFingerprintMatchDisposition disposition,
        string reason) =>
        new(
            new AudioFingerprintMatch(
                measurement.OverallSimilarity,
                measurement.OverlapFrames,
                measurement.OffsetFrames,
                disposition,
                reason),
            measurement);

    private static void ValidateOptions(AudioFingerprintStructuralOptions options)
    {
        if (options.CandidateSimilarityThreshold is < 0 or > 1 ||
            options.MatchSimilarityThreshold is < 0 or > 1 ||
            options.MinimumSegmentSimilarity is < 0 or > 1 ||
            options.MinimumCoverageFraction is <= 0 or > 1)
        {
            throw new ArgumentOutOfRangeException(nameof(options));
        }
        if (options.MatchSimilarityThreshold < options.CandidateSimilarityThreshold)
            throw new ArgumentException("Match threshold cannot be below candidate threshold.", nameof(options));
        if (options.MaximumDurationDifference < TimeSpan.Zero ||
            options.MaximumAlignmentOffsetFrames < 0 ||
            options.MaximumCandidateAlignmentOffsetFrames < options.MaximumAlignmentOffsetFrames ||
            options.SegmentCount < 2)
        {
            throw new ArgumentOutOfRangeException(nameof(options));
        }
    }
}
