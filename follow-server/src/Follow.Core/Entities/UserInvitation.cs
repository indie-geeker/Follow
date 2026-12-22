namespace Follow.Core.Entities;

public class UserInvitation : BaseEntity
{
    public required byte[] TokenHash { get; set; }
    public UserRole Role { get; set; } = UserRole.Member;
    public DateTime ExpiresAt { get; set; }
    public DateTime? UsedAt { get; set; }
    public DateTime? RevokedAt { get; set; }
    public Guid? CreatedByUserId { get; set; }
    public string? IntendedEmail { get; set; }
    public int Version { get; set; }

    public User? CreatedByUser { get; set; }
}
