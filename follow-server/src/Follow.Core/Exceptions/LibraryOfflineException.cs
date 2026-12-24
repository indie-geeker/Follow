namespace Follow.Core.Exceptions;

/// <summary>
/// The direct-read library root cannot be read right now (for example an ejected external drive).
/// Distinct from a missing file: the track is expected to play again once the drive returns.
/// </summary>
public sealed class LibraryOfflineException : IOException
{
    public const string ErrorCode = "LIBRARY_OFFLINE";

    public LibraryOfflineException()
        : base("音乐库暂时离线，请检查服务器上的音乐硬盘或目录挂载。") { }
}
