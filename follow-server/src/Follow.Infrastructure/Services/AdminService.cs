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
    private readonly IPasswordHasher _passwordHasher;
    private readonly IConfiguration? _configuration;

    public AdminService(
        FollowDbContext context,
        IPasswordHasher passwordHasher,
        IConfiguration? configuration = null)
    {
        _context = context;
        _passwordHasher = passwordHasher;
        _configuration = configuration;
    }

    public async Task<AdminUserDto> CreateUserAsync(CreateUserRequest request)
    {
        var credentials = UserCredentialPolicy.NormalizeAndValidate(
            request.Username,
            request.Email,
            request.Password);

        var role = request.Role switch
        {
            var value when string.Equals(value, nameof(UserRole.Member), StringComparison.OrdinalIgnoreCase) => UserRole.Member,
            var value when string.Equals(value, nameof(UserRole.Admin), StringComparison.OrdinalIgnoreCase) => UserRole.Admin,
            _ => throw new DomainValidationException("角色必须为 Member 或 Admin")
        };

        if (await _context.Users.AnyAsync(user => user.Email == credentials.Email))
        {
            throw new DomainConflictException("该邮箱已被注册");
        }

        if (await _context.Users.AnyAsync(user => user.Username == credentials.Username))
        {
            throw new DomainConflictException("该用户名已被使用");
        }

        var user = new User
        {
            Username = credentials.Username,
            Email = credentials.Email,
            PasswordHash = _passwordHasher.HashPassword(credentials.Password),
            Role = role
        };

        _context.Users.Add(user);
        try
        {
            await _context.SaveChangesAsync();
        }
        catch (DbUpdateException ex) when (ex.InnerException is Npgsql.PostgresException { SqlState: Npgsql.PostgresErrorCodes.UniqueViolation })
        {
            throw new DomainConflictException("用户名或邮箱已被使用", ex);
        }

        return ToAdminUserDto(user);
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

    public async Task<bool> DeleteUserAsync(Guid id)
    {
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

        if (await _context.MusicImportBatches.AsNoTracking().AnyAsync(b => b.RequestedByUserId == id))
            throw new DomainConflictException("该用户关联了音乐导入批次记录，无法删除。");

        if (await _context.TrackAudioRevisions.AsNoTracking().AnyAsync(r => r.ActingUserId == id))
            throw new DomainConflictException("该用户关联了音频修订审计记录，无法删除。");

        _context.Users.Remove(user);
        try
        {
            await _context.SaveChangesAsync();
        }
        catch (DbUpdateException exception) when (IsForeignKeyViolation(exception))
        {
            _context.ChangeTracker.Clear();
            throw new DomainConflictException("该用户仍被导入或修订审计记录引用，无法删除。", exception);
        }

        return true;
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
