namespace Follow.Shared.Errors;

public sealed class ApiContractException : Exception
{
    public ApiContractException(int statusCode, string errorCode, string message)
        : base(message)
    {
        StatusCode = statusCode;
        ErrorCode = errorCode;
    }

    public int StatusCode { get; }
    public string ErrorCode { get; }
}
