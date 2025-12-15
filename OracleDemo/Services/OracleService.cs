using System.Diagnostics;
using Oracle.ManagedDataAccess.Client;

namespace OracleDemo.Services;

public interface IOracleService
{
    Task<string> ExecuteSuccessfulQueryAsync();
    Task<string> TriggerColumnOverflowExceptionAsync();
}

public class OracleService : IOracleService
{
    private readonly string _connectionString;
    private readonly ILogger<OracleService> _logger;

    public OracleService(IConfiguration configuration, ILogger<OracleService> logger)
    {
        _connectionString = configuration.GetConnectionString("OracleDb") 
            ?? throw new InvalidOperationException("Oracle connection string not configured");
        _logger = logger;
        
        _logger.LogDebug("OracleService initialized with connection string configured");
    }

    public async Task<string> ExecuteSuccessfulQueryAsync()
    {
        var stopwatch = Stopwatch.StartNew();
        var operationId = Guid.NewGuid().ToString("N")[..8];
        
        _logger.LogInformation(
            "Starting successful query operation. OperationId={OperationId}",
            operationId);
        
        try
        {
            _logger.LogDebug(
                "Opening Oracle connection. OperationId={OperationId}",
                operationId);
            
            await using var connection = new OracleConnection(_connectionString);
            await connection.OpenAsync();
            
            var connectionTime = stopwatch.ElapsedMilliseconds;
            _logger.LogDebug(
                "Oracle connection opened in {ConnectionTimeMs}ms. OperationId={OperationId}, ServerVersion={ServerVersion}",
                connectionTime, operationId, connection.ServerVersion);
            
            await using var command = connection.CreateCommand();
            command.CommandText = "SELECT SYSDATE, USER FROM DUAL";
            
            _logger.LogDebug(
                "Executing query: {Query}. OperationId={OperationId}",
                command.CommandText, operationId);
            
            await using var reader = await command.ExecuteReaderAsync();
            if (await reader.ReadAsync())
            {
                var currentDate = reader.GetDateTime(0);
                var currentUser = reader.GetString(1);
                
                stopwatch.Stop();
                _logger.LogInformation(
                    "Query executed successfully. OperationId={OperationId}, Duration={DurationMs}ms, DbDate={DbDate}, DbUser={DbUser}",
                    operationId, stopwatch.ElapsedMilliseconds, currentDate, currentUser);
                
                return $"Connected successfully! Current Date: {currentDate:yyyy-MM-dd HH:mm:ss}, User: {currentUser}";
            }
            
            _logger.LogWarning(
                "Query returned no results. OperationId={OperationId}",
                operationId);
            return "Query returned no results";
        }
        catch (OracleException ex)
        {
            stopwatch.Stop();
            _logger.LogError(ex,
                "Oracle error during query execution. OperationId={OperationId}, Duration={DurationMs}ms, OracleErrorCode={OracleErrorCode}, ErrorMessage={ErrorMessage}",
                operationId, stopwatch.ElapsedMilliseconds, ex.Number, ex.Message);
            throw;
        }
        catch (Exception ex)
        {
            stopwatch.Stop();
            _logger.LogError(ex,
                "Unexpected error during query execution. OperationId={OperationId}, Duration={DurationMs}ms",
                operationId, stopwatch.ElapsedMilliseconds);
            throw;
        }
    }

    public async Task<string> TriggerColumnOverflowExceptionAsync()
    {
        var stopwatch = Stopwatch.StartNew();
        var operationId = Guid.NewGuid().ToString("N")[..8];
        
        _logger.LogInformation(
            "Starting column overflow trigger operation. OperationId={OperationId}",
            operationId);
        
        try
        {
            _logger.LogDebug(
                "Opening Oracle connection for error trigger. OperationId={OperationId}",
                operationId);
            
            await using var connection = new OracleConnection(_connectionString);
            await connection.OpenAsync();
            
            var connectionTime = stopwatch.ElapsedMilliseconds;
            _logger.LogDebug(
                "Oracle connection opened in {ConnectionTimeMs}ms. OperationId={OperationId}",
                connectionTime, operationId);

            // First, ensure the demo table exists with a small column
            await EnsureDemoTableExistsAsync(connection, operationId);

            // Now try to insert a value that's too large for the column
            await using var command = connection.CreateCommand();
            command.CommandText = @"
                INSERT INTO CONTRACT (ID, UOM) 
                VALUES (:id, :uom)";
            
            var recordId = Guid.NewGuid().ToString("N")[..10];
            var uomValue = "KWH"; // 3 characters, but column only allows 1
            
            command.Parameters.Add(new OracleParameter("id", recordId));
            command.Parameters.Add(new OracleParameter("uom", uomValue));
            
            _logger.LogInformation(
                "Attempting INSERT with oversized value. OperationId={OperationId}, Table={Table}, RecordId={RecordId}, UomValue={UomValue}, UomLength={UomLength}, MaxAllowed={MaxAllowed}",
                operationId, "CONTRACT", recordId, uomValue, uomValue.Length, 1);
            
            await command.ExecuteNonQueryAsync();
            
            stopwatch.Stop();
            _logger.LogWarning(
                "INSERT completed unexpectedly (error was not triggered). OperationId={OperationId}, Duration={DurationMs}ms",
                operationId, stopwatch.ElapsedMilliseconds);
            
            return "Insert completed (this should not happen)";
        }
        catch (OracleException ex)
        {
            stopwatch.Stop();
            _logger.LogError(ex,
                "Oracle exception triggered as expected. OperationId={OperationId}, Duration={DurationMs}ms, OracleErrorCode=ORA-{OracleErrorCode:D5}, ErrorMessage={ErrorMessage}",
                operationId, stopwatch.ElapsedMilliseconds, ex.Number, ex.Message);
            throw;
        }
        catch (Exception ex)
        {
            stopwatch.Stop();
            _logger.LogError(ex,
                "Unexpected error during column overflow trigger. OperationId={OperationId}, Duration={DurationMs}ms",
                operationId, stopwatch.ElapsedMilliseconds);
            throw;
        }
    }

    private async Task EnsureDemoTableExistsAsync(OracleConnection connection, string operationId)
    {
        _logger.LogDebug(
            "Ensuring demo table exists. OperationId={OperationId}",
            operationId);

        // Create table with intentionally small UOM column (VARCHAR2(1))
        // Table is created in the current user's schema
        await using var command = connection.CreateCommand();
        command.CommandText = @"
            BEGIN
                EXECUTE IMMEDIATE '
                    CREATE TABLE CONTRACT (
                        ID VARCHAR2(20) PRIMARY KEY,
                        UOM VARCHAR2(1) NOT NULL
                    )';
            EXCEPTION
                WHEN OTHERS THEN
                    IF SQLCODE != -955 THEN -- Table already exists
                        RAISE;
                    END IF;
            END;";
        
        await command.ExecuteNonQueryAsync();
        _logger.LogInformation(
            "Demo table CONTRACT ensured to exist with VARCHAR2(1) UOM column. OperationId={OperationId}",
            operationId);
    }
}

