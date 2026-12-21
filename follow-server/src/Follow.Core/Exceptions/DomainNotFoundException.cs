namespace Follow.Core.Exceptions;

public class DomainNotFoundException : KeyNotFoundException
{
    public DomainNotFoundException(string message) : base(message) { }

    public DomainNotFoundException(string message, Exception? innerException) : base(message, innerException) { }
}
