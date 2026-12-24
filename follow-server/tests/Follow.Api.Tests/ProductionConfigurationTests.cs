using System.Text.Json;
using Follow.Api.Security;
using Microsoft.AspNetCore.Builder;
using Microsoft.Extensions.Configuration;

namespace Follow.Api.Tests;

public class ProductionConfigurationTests
{
    [Fact]
    public void ForwardedHeaders_ParsesCommaSeparatedCidrsAndIgnoresBlankEntries()
    {
        var config = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["ForwardedHeaders:KnownNetworks:0"] = "172.16.0.0/12, 10.0.0.0/8",
                ["ForwardedHeaders:KnownNetworks:1"] = "   ",
                ["ForwardedHeaders:KnownNetworks:2"] = "192.168.0.0/16;fd00::/8"
            })
            .Build();

        var options = ForwardedHeadersConfiguration.CreateOptions(config);

        Assert.Equal(4, options.KnownIPNetworks.Count);
    }

    [Fact]
    public void AppSettings_DoesNotShipDatabaseJwtOrObjectStorageCredentials()
    {
        var serverRoot = Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../../"));
        using var document = JsonDocument.Parse(File.ReadAllText(Path.Combine(
            serverRoot,
            "src/Follow.Api/appsettings.json")));
        var root = document.RootElement;

        Assert.False(root.GetProperty("ConnectionStrings")
            .TryGetProperty("DefaultConnection", out _));
        Assert.False(root.GetProperty("JwtSettings")
            .TryGetProperty("SecretKey", out _));
        Assert.False(root.GetProperty("MinioSettings")
            .TryGetProperty("AccessKey", out _));
        Assert.False(root.GetProperty("MinioSettings")
            .TryGetProperty("SecretKey", out _));
    }

    [Fact]
    public void Program_FailsClosedWhenRequiredSecretsAreMissing()
    {
        var serverRoot = Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../../"));
        var source = File.ReadAllText(Path.Combine(serverRoot, "src/Follow.Api/Program.cs"));

        Assert.Contains("GetRequiredConnectionString", source);
        Assert.Contains("GetRequiredJwtSecret", source);
    }
}
