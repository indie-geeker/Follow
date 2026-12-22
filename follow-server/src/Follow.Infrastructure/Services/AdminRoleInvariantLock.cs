using Follow.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;

namespace Follow.Infrastructure.Services;

internal static class AdminRoleInvariantLock
{
    private const long AdvisoryLockKey = 7_218_214_338_607_421;

    public static async Task AcquireAsync(
        FollowDbContext context,
        CancellationToken cancellationToken = default)
    {
        if (!context.Database.IsRelational()) return;

        await context.Database.ExecuteSqlInterpolatedAsync(
            $"SELECT pg_advisory_xact_lock({AdvisoryLockKey})",
            cancellationToken);
    }
}
