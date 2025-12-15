using System.Diagnostics;
using Microsoft.AspNetCore.Mvc;
using Oracle.ManagedDataAccess.Client;
using OracleDemo.Services;

namespace OracleDemo.Controllers;

[ApiController]
[Route("api/[controller]")]
public class DatabaseController : ControllerBase
{
    private readonly IOracleService _oracleService;
    private readonly ILogger<DatabaseController> _logger;

    public DatabaseController(IOracleService oracleService, ILogger<DatabaseController> logger)
    {
        _oracleService = oracleService;
        _logger = logger;
    }

    [HttpGet("success")]
    public async Task<IActionResult> ExecuteSuccessQuery()
    {
        var requestId = HttpContext.TraceIdentifier;
        var stopwatch = Stopwatch.StartNew();
        
        _logger.LogInformation(
            "Received request for successful query. RequestId={RequestId}, Endpoint={Endpoint}, Method={Method}, RemoteIP={RemoteIP}",
            requestId, "/api/database/success", "GET", HttpContext.Connection.RemoteIpAddress);
        
        try
        {
            var result = await _oracleService.ExecuteSuccessfulQueryAsync();
            
            stopwatch.Stop();
            _logger.LogInformation(
                "Successful query completed. RequestId={RequestId}, Duration={DurationMs}ms, StatusCode={StatusCode}",
                requestId, stopwatch.ElapsedMilliseconds, 200);
            
            return Ok(new { success = true, message = result, requestId });
        }
        catch (OracleException ex)
        {
            stopwatch.Stop();
            _logger.LogError(ex,
                "Oracle exception during successful query attempt. RequestId={RequestId}, Duration={DurationMs}ms, OracleErrorCode=ORA-{OracleErrorCode:D5}, StatusCode={StatusCode}",
                requestId, stopwatch.ElapsedMilliseconds, ex.Number, 500);
            
            return StatusCode(500, new { 
                success = false, 
                error = ex.Message,
                oracleErrorCode = ex.Number,
                requestId
            });
        }
        catch (Exception ex)
        {
            stopwatch.Stop();
            _logger.LogError(ex,
                "Unexpected error during successful query. RequestId={RequestId}, Duration={DurationMs}ms, ExceptionType={ExceptionType}, StatusCode={StatusCode}",
                requestId, stopwatch.ElapsedMilliseconds, ex.GetType().Name, 500);
            
            return StatusCode(500, new { success = false, error = ex.Message, requestId });
        }
    }

    [HttpPost("trigger-error")]
    public async Task<IActionResult> TriggerError()
    {
        var requestId = HttpContext.TraceIdentifier;
        var stopwatch = Stopwatch.StartNew();
        
        _logger.LogInformation(
            "Received request to trigger Oracle error. RequestId={RequestId}, Endpoint={Endpoint}, Method={Method}, RemoteIP={RemoteIP}",
            requestId, "/api/database/trigger-error", "POST", HttpContext.Connection.RemoteIpAddress);
        
        try
        {
            var result = await _oracleService.TriggerColumnOverflowExceptionAsync();
            
            stopwatch.Stop();
            _logger.LogWarning(
                "Error trigger completed without exception (unexpected). RequestId={RequestId}, Duration={DurationMs}ms, StatusCode={StatusCode}",
                requestId, stopwatch.ElapsedMilliseconds, 200);
            
            return Ok(new { success = true, message = result, requestId });
        }
        catch (OracleException ex)
        {
            stopwatch.Stop();
            _logger.LogInformation(
                "Oracle exception triggered successfully. RequestId={RequestId}, Duration={DurationMs}ms, OracleErrorCode=ORA-{OracleErrorCode:D5}, ExceptionType={ExceptionType}, StatusCode={StatusCode}",
                requestId, stopwatch.ElapsedMilliseconds, ex.Number, ex.GetType().FullName, 500);
            
            // Log the full exception at debug level for troubleshooting
            _logger.LogDebug(
                "Full Oracle exception details. RequestId={RequestId}, FullException={FullException}",
                requestId, ex.ToString());
            
            // Return the full exception details for demonstration
            return StatusCode(500, new { 
                success = false, 
                error = ex.Message,
                oracleErrorCode = ex.Number,
                errorType = ex.GetType().FullName,
                fullException = ex.ToString(),
                requestId
            });
        }
        catch (Exception ex)
        {
            stopwatch.Stop();
            _logger.LogError(ex,
                "Unexpected error while triggering Oracle exception. RequestId={RequestId}, Duration={DurationMs}ms, ExceptionType={ExceptionType}, StatusCode={StatusCode}",
                requestId, stopwatch.ElapsedMilliseconds, ex.GetType().Name, 500);
            
            return StatusCode(500, new { 
                success = false, 
                error = ex.Message,
                errorType = ex.GetType().FullName,
                requestId
            });
        }
    }

    [HttpGet("health")]
    public IActionResult Health()
    {
        var requestId = HttpContext.TraceIdentifier;
        
        _logger.LogDebug(
            "Health check requested. RequestId={RequestId}",
            requestId);
        
        return Ok(new { status = "healthy", timestamp = DateTime.UtcNow, requestId });
    }
}

