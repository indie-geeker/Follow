namespace Follow.Infrastructure.Options;

public enum RegistrationMode
{
    AdminOnly,
    Open
}

public sealed class AuthOptions
{
    public const string SectionName = "Auth";
    public RegistrationMode RegistrationMode { get; init; } = RegistrationMode.AdminOnly;
    public bool RegistrationEnabled => RegistrationMode == RegistrationMode.Open;
}
