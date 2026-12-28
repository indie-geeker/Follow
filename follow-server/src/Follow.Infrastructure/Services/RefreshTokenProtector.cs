using System.Security.Cryptography;
using System.Text;
using Microsoft.Extensions.Configuration;

namespace Follow.Infrastructure.Services;

public sealed class RefreshTokenProtector
{
    private const int SecretSize = 32;
    private readonly byte[] _rotationKey;

    public RefreshTokenProtector(IConfiguration configuration)
    {
        var secretKey = configuration["JwtSettings:SecretKey"]
            ?? throw new InvalidOperationException("JWT SecretKey not configured");
        _rotationKey = HMACSHA256.HashData(
            Encoding.UTF8.GetBytes(secretKey),
            "follow-refresh-rotation"u8);
    }

    public IssuedRefreshToken Issue(Guid sessionId) =>
        Create(sessionId, RandomNumberGenerator.GetBytes(SecretSize));

    /// <summary>
    /// Derives the token that replaces <paramref name="token"/>. The same token always has the
    /// same successor, so a client that lost the reply can be sent it again without storing it.
    /// </summary>
    public IssuedRefreshToken IssueSuccessor(string? token)
    {
        if (!TryReadSecret(token, out var sessionId, out var secret))
            throw new ArgumentException("The refresh token is malformed.", nameof(token));

        byte[] source = [.. sessionId.ToByteArray(), .. secret];
        return Create(sessionId, HMACSHA256.HashData(_rotationKey, source));
    }

    private static IssuedRefreshToken Create(Guid sessionId, byte[] secret)
    {
        var encodedSecret = Convert.ToBase64String(secret)
            .TrimEnd('=')
            .Replace('+', '-')
            .Replace('/', '_');

        return new IssuedRefreshToken(
            $"{sessionId:N}.{encodedSecret}",
            SHA256.HashData(secret));
    }

    public bool TryRead(string? token, out Guid sessionId, out byte[] hash)
    {
        hash = [];
        if (!TryReadSecret(token, out sessionId, out var secret)) return false;
        hash = SHA256.HashData(secret);
        return true;
    }

    private static bool TryReadSecret(string? token, out Guid sessionId, out byte[] secret)
    {
        sessionId = Guid.Empty;
        secret = [];
        if (string.IsNullOrWhiteSpace(token)) return false;

        var parts = token.Split('.', 2, StringSplitOptions.None);
        if (parts.Length != 2 || !Guid.TryParseExact(parts[0], "N", out sessionId))
        {
            return false;
        }

        try
        {
            var encoded = parts[1].Replace('-', '+').Replace('_', '/');
            encoded = encoded.PadRight(encoded.Length + ((4 - encoded.Length % 4) % 4), '=');
            secret = Convert.FromBase64String(encoded);
            return secret.Length == SecretSize;
        }
        catch (FormatException)
        {
            return false;
        }
    }

    public static bool Matches(byte[] expected, byte[] actual) =>
        expected.Length == actual.Length &&
        CryptographicOperations.FixedTimeEquals(expected, actual);
}

public sealed record IssuedRefreshToken(string Token, byte[] Hash);
