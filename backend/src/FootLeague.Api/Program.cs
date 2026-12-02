using System.Text.Json;
using System.Security.Cryptography;
using FootLeague.Api;
using FootLeague.Infrastructure;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;
using FootLeague.Infrastructure.Health;
using Microsoft.AspNetCore.Diagnostics.HealthChecks;
using Microsoft.Extensions.Diagnostics.HealthChecks;

var builder = WebApplication.CreateBuilder(args);
builder.Services.AddDbContext<LeagueDb>(options =>
    options.UseNpgsql(builder.Configuration.GetConnectionString("Postgres")));
var key = new SymmetricSecurityKey(RandomNumberGenerator.GetBytes(32));
builder.Services.AddAuthentication("Bearer").AddJwtBearer(options =>
{
    options.MapInboundClaims = false;
    options.TokenValidationParameters = new()
    {
        ValidIssuer = LeagueEndpoints.Issuer,
        ValidAudience = LeagueEndpoints.Audience,
        IssuerSigningKey = key,
        ValidateIssuerSigningKey = true,
        ValidateLifetime = true,
        ValidAlgorithms = [SecurityAlgorithms.HmacSha256]
    };
});
builder.Services.AddAuthorization();

builder.Services
    .AddHealthChecks()
    .AddCheck<PostgreSqlHealthCheck>(
        PostgreSqlHealthCheck.Name,
        failureStatus: HealthStatus.Unhealthy,
        tags: ["ready"],
        timeout: TimeSpan.FromSeconds(5));

var app = builder.Build();
if (args.Contains("--grant-manager") || args.Contains("--grant-referee"))
{
    if (!app.Environment.IsDevelopment()) throw new InvalidOperationException("Development only.");
    using var scope = app.Services.CreateScope();
    await LeagueEndpoints.GrantManager(scope.ServiceProvider.GetRequiredService<LeagueDb>(), args.Contains("--grant-referee") ? "REFEREE" : "TEAM_MANAGER");
    return;
}
if (args.Contains("--seed-demo"))
{
    if (!app.Environment.IsDevelopment()) throw new InvalidOperationException("Development only.");
    using var scope = app.Services.CreateScope();
    await LeagueEndpoints.SeedDemo(scope.ServiceProvider.GetRequiredService<LeagueDb>(),
        Environment.GetEnvironmentVariable("FOOTLEAGUE_DEMO_PASSWORD"));
    return;
}
app.UseAuthentication();
app.UseAuthorization();
app.MapLeagues(key);
app.MapRegistrations();
app.MapSchedules();
app.MapStandings();
app.MapTournaments();
app.MapPublicPlatform();
app.MapMatchCenter();

app.MapGet("/", () => Results.Ok(new
{
    service = "FootLeague API",
    status = "Running",
}));

app.MapHealthChecks("/health", new HealthCheckOptions
{
    ResultStatusCodes =
    {
        [HealthStatus.Healthy] = StatusCodes.Status200OK,
        [HealthStatus.Degraded] = StatusCodes.Status200OK,
        [HealthStatus.Unhealthy] = StatusCodes.Status503ServiceUnavailable,
    },
    ResponseWriter = async (context, report) =>
    {
        context.Response.ContentType = "application/json; charset=utf-8";

        var payload = new
        {
            status = report.Status.ToString(),
            checkedAtUtc = DateTimeOffset.UtcNow,
            totalDurationMilliseconds = Math.Round(report.TotalDuration.TotalMilliseconds, 2),
            checks = report.Entries.Select(entry => new
            {
                name = entry.Key,
                status = entry.Value.Status.ToString(),
                description = entry.Value.Description,
                durationMilliseconds = Math.Round(entry.Value.Duration.TotalMilliseconds, 2),
            }),
        };

        await context.Response.WriteAsync(JsonSerializer.Serialize(payload));
    },
});

app.Run();

public partial class Program;
