using FootLeague.Infrastructure.Health;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Diagnostics.HealthChecks;

namespace FootLeague.Tests;

public sealed class PostgreSqlHealthCheckTests
{
    [Fact]
    public async Task CheckHealthAsync_WhenConnectionStringIsMissing_ReturnsUnhealthy()
    {
        var configuration = new ConfigurationBuilder().Build();
        var healthCheck = new PostgreSqlHealthCheck(configuration);

        var result = await healthCheck.CheckHealthAsync(new HealthCheckContext());

        Assert.Equal(HealthStatus.Unhealthy, result.Status);
        Assert.Contains("ConnectionStrings__Postgres", result.Description);
    }
}
