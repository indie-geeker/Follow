using Follow.Core.Entities;
using Follow.Core.Exceptions;
using Follow.Core.Interfaces;
using Follow.Core.Services;
using Follow.Infrastructure.Data;
using Follow.Shared.DTOs;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Npgsql;

namespace Follow.Infrastructure.Services;

/// <summary>
/// Admin service for user management and dashboard stats
/// </summary>
public class AdminService : IAdminService
{
    private readonly FollowDbContext _context;
    private readonly IConfiguration? _configuration;

    public AdminService(
        FollowDbContext context,
        IConfiguration? configuration = null)
    {
        _context = context;
        _configuration = configuration;
    }

    public async Task<(List<AdminUserDto> Users, int TotalCount)> GetUsersAsync(int page = 1, int pageSize = 20, string? search = null, UserRole? role = null)
    {
        var offset = PaginationPolicy.GetOffset(page, pageSize);
        var query = _context.Users.AsNoTracking().AsQueryable();

        if (role.HasValue)
        {
            query = query.Where(u => u.Role == role.Value);
        }

        if (!string.IsNullOrWhiteSpace(search))
        {
            var searchLower = search.ToLower();
            query = query.Where(u => 
                u.Username.ToLower().Contains(searchLower) ||
                u.Email.ToLower().Contains(searchLower));
        }

        var totalCount = await query.CountAsync();

        var users = await query
            .OrderByDescending(u => u.CreatedAt)
            .ThenBy(u => u.Id)
            .Skip(offset)
            .Take(pageSize)
            .Select(u => new AdminUserDto(
                u.Id,
                u.Username,
                u.Email,
                u.Role.ToString(),
                u.AvatarUrl,
                u.CreatedAt,
                u.Playlists.Count,
                u.Favorites.Count
            ))
            .ToListAsync();

        return (users, totalCount);
    }

    public async Task<AdminUserDto?> GetUserByIdAsync(Guid id)
    {
        return await _context.Users
            .AsNoTracking()
            .Where(u => u.Id == id)
            .Select(u => new AdminUserDto(
                u.Id,
                u.Username,
                u.Email,
                u.Role.ToString(),
                u.AvatarUrl,
                u.CreatedAt,
                u.Playlists.Count,
                u.Favorites.Count
            ))
            .FirstOrDefaultAsync();
    }

    public async Task<AdminUserDto?> UpdateUserRoleAsync(Guid id, UserRole role)
    {
        await using var transaction = _context.Database.IsRelational()
            ? await _context.Database.BeginTransactionAsync()
            : null;
        try
        {
            if (transaction != null)
            {
                await AdminRoleInvariantLock.AcquireAsync(_context);
            }

            var user = await _context.Users
                .Include(u => u.Sessions)
                .FirstOrDefaultAsync(u => u.Id == id);

            if (user == null) return null;

            if (user.Role != role)
            {
                if (user.Role == UserRole.Admin && role != UserRole.Admin)
                {
                    if (IsEnvironmentAdmin(user))
                        throw new DomainConflictException("不能降级部署环境配置的管理员账号");
                    var adminCount = await _context.Users.CountAsync(item =>
                        item.Role == UserRole.Admin);
                    if (adminCount <= 1)
                        throw new DomainConflictException("不能降级最后一个管理员");
                }

                user.Role = role;
                var now = DateTime.UtcNow;
                foreach (var session in user.Sessions.Where(item => item.RevokedAt == null))
                {
                    session.RevokedAt = now;
                    session.RevokedReason = "role-changed";
                    session.Version++;
                }
                await _context.SaveChangesAsync();
            }

            if (transaction != null)
            {
                await transaction.CommitAsync();
            }

            var playlistCount = await _context.Playlists.AsNoTracking().CountAsync(p => p.UserId == id);
            var favoriteCount = await _context.Favorites.AsNoTracking().CountAsync(f => f.UserId == id);

            return new AdminUserDto(
                user.Id,
                user.Username,
                user.Email,
                user.Role.ToString(),
                user.AvatarUrl,
                user.CreatedAt,
                playlistCount,
                favoriteCount);
        }
        catch
        {
            if (transaction != null)
            {
                await transaction.RollbackAsync();
            }

            throw;
        }
    }

    public async Task<bool> DeleteUserAsync(Guid id)
    {
        await using var transaction = _context.Database.IsRelational()
            ? await _context.Database.BeginTransactionAsync()
            : null;
        try
        {
            if (transaction != null)
            {
                await AdminRoleInvariantLock.AcquireAsync(_context);
            }

            var user = await _context.Users.FindAsync(id);
            if (user == null) return false;

            // Prevent deleting the environment bootstrap admin or the last admin
            if (user.Role == UserRole.Admin)
            {
                if (IsEnvironmentAdmin(user))
                    throw new DomainConflictException("不能删除部署环境配置的管理员账号");
                var adminCount = await _context.Users.CountAsync(u => u.Role == UserRole.Admin);
                if (adminCount <= 1)
                    throw new DomainConflictException("不能删除最后一个管理员");
            }

            _context.Users.Remove(user);
            await _context.SaveChangesAsync();
            if (transaction != null)
            {
                await transaction.CommitAsync();
            }

            return true;
        }
        catch
        {
            if (transaction != null)
            {
                await transaction.RollbackAsync();
            }

            throw;
        }
    }

    public async Task<DashboardStatsDto> GetDashboardStatsAsync()
    {
        var stats = new DashboardStatsDto(
            TotalUsers: await _context.Users.CountAsync(),
            TotalTracks: await _context.Tracks.CountAsync(t => t.MissingSince == null),
            TotalArtists: await _context.Artists.CountAsync(),
            TotalAlbums: await _context.Albums.CountAsync(),
            TotalPlaylists: await _context.Playlists.CountAsync()
        );

        return stats;
    }

    private bool IsEnvironmentAdmin(User user)
    {
        if (_configuration == null) return false;
        var admin = _configuration.GetSection(AdminAccountOptions.SectionName);
        var adminUsername = UserCredentialPolicy.NormalizeLoginIdentifier(admin["Username"] ?? "");
        var adminEmail = UserCredentialPolicy.NormalizeLoginIdentifier(admin["Email"] ?? "");
        return (!string.IsNullOrEmpty(adminUsername) && user.Username == adminUsername) ||
               (!string.IsNullOrEmpty(adminEmail) && user.Email == adminEmail);
    }

    private static bool IsForeignKeyViolation(DbUpdateException exception) =>
        exception.InnerException is PostgresException
        {
            SqlState: PostgresErrorCodes.ForeignKeyViolation
        };

    private static AdminUserDto ToAdminUserDto(User user) => new(
        user.Id,
        user.Username,
        user.Email,
        user.Role.ToString(),
        user.AvatarUrl,
        user.CreatedAt,
        user.Playlists.Count,
        user.Favorites.Count);
}
