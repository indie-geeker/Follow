using Follow.Core.Services;

namespace Follow.Core.Tests;

public class UserCredentialPolicyTests
{
    [Fact]
    public void NormalizeLoginIdentifier_CanonicalizesUsernameOrEmailInput()
    {
        Assert.Equal(
            "admin.user",
            UserCredentialPolicy.NormalizeLoginIdentifier("  Ａdmin.User  "));
        Assert.Equal(
            "admin@example.com",
            UserCredentialPolicy.NormalizeLoginIdentifier("  Admin@Example.COM  "));
    }

    [Fact]
    public void NormalizeAndValidate_CanonicalizesUsernameAndEmail()
    {
        var result = UserCredentialPolicy.NormalizeAndValidate(
            "  Ａdmin.User  ",
            "  Admin@Example.COM ",
            "StrongPassword!2026");

        Assert.Equal("admin.user", result.Username);
        Assert.Equal("admin@example.com", result.Email);
        Assert.Equal("StrongPassword!2026", result.Password);
    }

    [Fact]
    public void NormalizeAndValidate_AcceptsPasswordAtMinimumLength()
    {
        var result = UserCredentialPolicy.NormalizeAndValidate(
            "member",
            "member@example.com",
            "Aa1!bc");

        Assert.Equal("Aa1!bc", result.Password);
    }

    [Fact]
    public void LocalDevelopmentAdminCredentials_SatisfyPolicy()
    {
        var result = UserCredentialPolicy.NormalizeAndValidate(
            "admin",
            "admin@follow.local",
            "FollowDev!123");

        Assert.Equal("admin", result.Username);
        Assert.Equal("admin@follow.local", result.Email);
        Assert.Equal("FollowDev!123", result.Password);
    }

    [Theory]
    [InlineData("ab")]
    [InlineData(" user name ")]
    [InlineData("_admin")]
    [InlineData("admin_")]
    [InlineData("admin@name")]
    [InlineData("abcdefghijklmnopqrstuvwxyz1234567")]
    public void NormalizeAndValidate_RejectsInvalidUsername(string username)
    {
        Assert.ThrowsAny<ArgumentException>(() => UserCredentialPolicy.NormalizeAndValidate(
            username,
            "member@example.com",
            "StrongPassword!2026"));
    }

    [Theory]
    [InlineData("lowercaseonly!2026")]
    [InlineData("UPPERCASEONLY!2026")]
    [InlineData("NoDigitsHere!Pass")]
    [InlineData("NoSpecialHere2026")]
    [InlineData("abcdef")]
    [InlineData("ABCDEF")]
    [InlineData("123456")]
    [InlineData("!!!!!!")]
    public void NormalizeAndValidate_AcceptsPasswordWithoutCharacterMix(string password)
    {
        var result = UserCredentialPolicy.NormalizeAndValidate(
            "member",
            "member@example.com",
            password);

        Assert.Equal(password, result.Password);
    }

    [Theory]
    [InlineData("")]
    [InlineData("Aa1!b")]
    [InlineData("Has WhiteSpace!2026")]
    [InlineData("Has\tTab2026")]
    [InlineData("Has\0Control2026")]
    public void NormalizeAndValidate_RejectsInvalidPassword(string password)
    {
        Assert.ThrowsAny<ArgumentException>(() => UserCredentialPolicy.NormalizeAndValidate(
            "member",
            "member@example.com",
            password));
    }

    [Fact]
    public void NormalizeAndValidate_EnforcesMaximumPasswordLength()
    {
        var password = new string('a', UserCredentialPolicy.MaximumPasswordLength);
        var result = UserCredentialPolicy.NormalizeAndValidate(
            "member",
            "member@example.com",
            password);

        Assert.Equal(password, result.Password);
        Assert.ThrowsAny<ArgumentException>(() => UserCredentialPolicy.NormalizeAndValidate(
            "member",
            "member@example.com",
            password + "a"));
    }

    [Theory]
    [InlineData("not-an-email")]
    [InlineData("name@")]
    [InlineData("@example.com")]
    public void NormalizeAndValidate_RejectsInvalidEmail(string email)
    {
        Assert.ThrowsAny<ArgumentException>(() => UserCredentialPolicy.NormalizeAndValidate(
            "member",
            email,
            "StrongPassword!2026"));
    }
}
