namespace Follow.Core.Exceptions;

public class DomainUnauthorizedException : UnauthorizedAccessException
{
    public DomainUnauthorizedException(string message) : base(message) { }

    public DomainUnauthorizedException(string message, Exception? innerException) : base(message, innerException) { }
}
