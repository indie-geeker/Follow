namespace Follow.Core.Exceptions;

public class DomainConflictException : InvalidOperationException
{
    public DomainConflictException(string message) : base(message) { }

    public DomainConflictException(string message, Exception? innerException) : base(message, innerException) { }
}
