namespace Follow.Infrastructure.Options;

public sealed class LrcLibOptions
{
    public bool Enabled { get; set; }
    public string BaseUrl { get; set; } = "https://lrclib.net/";
    public int RetryNotFoundAfterDays { get; set; } = 14;
    public bool AllowPlainTextFallback { get; set; } = true;
    public bool AutoFetch { get; set; }
    public int BackfillDelayMilliseconds { get; set; } = 300;
}
