using Follow.Core.Exceptions;
using Follow.Shared.DTOs;
using Follow.Shared.Errors;
using Microsoft.EntityFrameworkCore;

namespace Follow.Api.Middleware;

public class GlobalExceptionHandler : IMiddleware
{
    public const string GenericServerErrorMessage = "服务器内部错误";

    private readonly ILogger<GlobalExceptionHandler> _logger;

    public GlobalExceptionHandler(ILogger<GlobalExceptionHandler> logger)
    {
        _logger = logger;
    }

    public async Task InvokeAsync(HttpContext context, RequestDelegate next)
    {
        try
        {
            await next(context);
        }
        catch (OperationCanceledException) when (context.RequestAborted.IsCancellationRequested)
        {
            _logger.LogDebug("Request was cancelled by the client.");
        }
        catch (Exception ex)
        {
            if (context.Response.HasStarted)
            {
                _logger.LogError(
                    ex,
                    "An unhandled exception occurred after the response started.");
                throw;
            }

            if (ex is ApiContractException or DomainValidationException or DomainConflictException or DomainNotFoundException or DomainUnauthorizedException or BadHttpRequestException or InvalidDataException or DbUpdateConcurrencyException)
                _logger.LogWarning("Request rejected: {Message}", ex.Message);
            else
                _logger.LogError(ex, "An unhandled exception occurred.");
            context.Response.Clear();
            await HandleExceptionAsync(context, ex);
        }
    }

    private static async Task HandleExceptionAsync(HttpContext context, Exception exception)
    {
        context.Response.ContentType = "application/json";

        var (statusCode, responseCode, errorCode, message) = exception switch
        {
            ApiContractException contract => (
                contract.StatusCode,
                contract.StatusCode,
                contract.ErrorCode,
                contract.Message),
            DomainUnauthorizedException => (StatusCodes.Status401Unauthorized, 401, (string?)null, exception.Message),
            DomainNotFoundException => (StatusCodes.Status404NotFound, 404, (string?)null, exception.Message),
            DomainConflictException => (StatusCodes.Status409Conflict, 409, (string?)null, exception.Message),
            DomainValidationException => (StatusCodes.Status400BadRequest, 400, (string?)null, exception.Message),
            DbUpdateConcurrencyException => (StatusCodes.Status409Conflict, 409, (string?)null, "数据已被其他操作修改，请刷新后重试"),
            BadHttpRequestException badRequest => (badRequest.StatusCode, badRequest.StatusCode, (string?)null, SafeBadRequestMessage(badRequest.StatusCode)),
            InvalidDataException => (StatusCodes.Status400BadRequest, StatusCodes.Status400BadRequest, (string?)null, "请求数据格式无效或超过大小限制"),
            _ => (StatusCodes.Status500InternalServerError, 500, (string?)null, GenericServerErrorMessage)
        };

        context.Response.StatusCode = statusCode;

        var response = ApiResponse.Error(responseCode, message, errorCode);

        await context.Response.WriteAsJsonAsync(response);
    }

    private static string SafeBadRequestMessage(int statusCode) => statusCode switch
    {
        StatusCodes.Status413PayloadTooLarge => "请求体超过允许的大小限制",
        StatusCodes.Status415UnsupportedMediaType => "不支持的请求媒体类型",
        StatusCodes.Status408RequestTimeout => "请求超时",
        _ => "请求格式或参数无效"
    };
}
