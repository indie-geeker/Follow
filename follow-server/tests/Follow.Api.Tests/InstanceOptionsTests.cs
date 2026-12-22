using System.Reflection;
using System.Text.Json;

namespace Follow.Api.Tests;

public class InstanceOptionsTests
{
    private static readonly Assembly ApiAssembly = typeof(Program).Assembly;

    [Fact]
    public void DeploymentConfiguration_RequiresOperatorOwnedInstanceIdentityAndUrls()
    {
        var repositoryRoot = Path.GetFullPath(Path.Combine(
            AppContext.BaseDirectory,
            "../../../../../../"));
        using var development = JsonDocument.Parse(File.ReadAllText(Path.Combine(
            repositoryRoot,
            "follow-server/src/Follow.Api/appsettings.Development.json")));
        var instance = development.RootElement.GetProperty("Instance");
        Assert.True(Guid.TryParse(instance.GetProperty("InstanceId").GetString(), out _));
        Assert.Equal("http", new Uri(instance.GetProperty("PrivacyPolicyUrl").GetString()!).Scheme);

        var compose = File.ReadAllText(Path.Combine(repositoryRoot, "docker-compose.yml"));
        var environment = File.ReadAllText(Path.Combine(repositoryRoot, ".env.example"));
        Assert.Contains("Instance__InstanceId", compose);
        Assert.Contains("Instance__PrivacyPolicyUrl", compose);
        Assert.Contains("FOLLOW_INSTANCE_ID", environment);
        Assert.Contains("FOLLOW_PRIVACY_POLICY_URL", environment);
    }

    [Fact]
    public void ProductionConfiguration_AcceptsCompleteTrustedHttpsMetadata()
    {
        var options = CreateValidOptions();

        var runtime = InvokeRuntime(options, "Production");

        Assert.Equal(Guid.Parse("0d42c6af-0e45-4cd4-aef8-7ed602f191aa"), Get(runtime, "InstanceId"));
        Assert.Equal("Family Music", Get(runtime, "InstanceName"));
    }

    [Theory]
    [InlineData("InstanceId", "not-a-guid")]
    [InlineData("MinimumClientVersion", "version-one")]
    [InlineData("ApiBasePath", "/api/../private")]
    [InlineData("PrivacyPolicyUrl", "http://music.example.com/privacy")]
    [InlineData("PrivacyPolicyUrl", "https://user:pass@music.example.com/privacy")]
    [InlineData("TermsUrl", "https://music.example.com/terms?from=app")]
    [InlineData("SupportUrl", "https://music.example.com/support#contact")]
    public void ProductionConfiguration_RejectsInvalidPublicMetadata(string property, string value)
    {
        var options = CreateValidOptions();
        Set(options, property, value);

        var exception = Assert.Throws<TargetInvocationException>(() =>
            InvokeRuntime(options, "Production"));

        Assert.IsType<InvalidOperationException>(exception.InnerException);
    }

    [Fact]
    public void Configuration_RejectsAMissingCapability()
    {
        var options = CreateValidOptions();
        var capabilities = Get(options, "Capabilities")!;
        Set(capabilities, "Invitations", null);

        var exception = Assert.Throws<TargetInvocationException>(() =>
            InvokeRuntime(options, "Production"));

        Assert.IsType<InvalidOperationException>(exception.InnerException);
    }

    [Fact]
    public void Development_AllowsOnlyLoopbackHttpPolicyUrls()
    {
        var options = CreateValidOptions();
        Set(options, "PrivacyPolicyUrl", "http://localhost:5050/privacy");
        Set(options, "TermsUrl", "http://127.0.0.1:5050/terms");
        Set(options, "SupportUrl", "http://[::1]:5050/support");

        var runtime = InvokeRuntime(options, "Development");

        Assert.NotNull(runtime);
    }

    [Fact]
    public void Development_RejectsNonLoopbackHttpPolicyUrls()
    {
        var options = CreateValidOptions();
        Set(options, "PrivacyPolicyUrl", "http://music.example.com/privacy");

        var exception = Assert.Throws<TargetInvocationException>(() =>
            InvokeRuntime(options, "Development"));

        Assert.IsType<InvalidOperationException>(exception.InnerException);
    }

    private static object CreateValidOptions()
    {
        var optionsType = ApiAssembly.GetType("Follow.Api.Configuration.InstanceOptions");
        Assert.NotNull(optionsType);
        var capabilitiesType = ApiAssembly.GetType("Follow.Api.Configuration.InstanceCapabilitiesOptions");
        Assert.NotNull(capabilitiesType);

        var options = Activator.CreateInstance(optionsType)!;
        Set(options, "InstanceId", "0d42c6af-0e45-4cd4-aef8-7ed602f191aa");
        Set(options, "InstanceName", "Family Music");
        Set(options, "ProtocolVersion", 1);
        Set(options, "MinimumClientVersion", "0.1.0");
        Set(options, "ApiBasePath", "/api");
        Set(options, "PrivacyPolicyUrl", "https://music.example.com/privacy");
        Set(options, "TermsUrl", "https://music.example.com/terms");
        Set(options, "SupportUrl", "https://music.example.com/support");

        var capabilities = Activator.CreateInstance(capabilitiesType)!;
        Set(capabilities, "Invitations", true);
        Set(capabilities, "AccountDeletion", true);
        Set(capabilities, "RangeStreaming", true);
        Set(capabilities, "Lyrics", true);
        Set(capabilities, "OfflineDownloads", true);
        Set(options, "Capabilities", capabilities);
        return options;
    }

    private static object InvokeRuntime(object options, string environment)
    {
        var method = options.GetType().GetMethod(
            "ToRuntimeSettings",
            BindingFlags.Instance | BindingFlags.Public);
        Assert.NotNull(method);
        return method.Invoke(options, [environment])!;
    }

    private static object? Get(object target, string property)
    {
        var info = target.GetType().GetProperty(property);
        Assert.NotNull(info);
        return info.GetValue(target);
    }

    private static void Set(object target, string property, object? value)
    {
        var info = target.GetType().GetProperty(property);
        Assert.NotNull(info);
        info.SetValue(target, value);
    }
}
