using System.Security.Claims;
using System.Text.Json;
using FootLeague.Domain;
using FootLeague.Infrastructure;
using Microsoft.EntityFrameworkCore;

namespace FootLeague.Api;

internal static class ResultEndpoints
{
    internal sealed record ResultInput(JsonElement HomeScore, JsonElement AwayScore);

    internal static void MapResults(this RouteGroupBuilder group)
    {
        group.MapGet("/{fixture:guid}/result", async (Guid league, Guid fixture, ClaimsPrincipal principal, LeagueDb db) =>
        {
            var actor = Guid.Parse(principal.FindFirstValue("sub")!);
            if (!await ScheduleEndpoints.Allowed(db, actor, league, false)) return Results.Forbid();
            return await Read(db, league, fixture, actor);
        });
        group.MapPost("/{fixture:guid}/result", async (Guid league, Guid fixture, ResultInput input, ClaimsPrincipal principal, LeagueDb db) =>
        {
            var actor = Guid.Parse(principal.FindFirstValue("sub")!);
            if (!await ScheduleEndpoints.Allowed(db, actor, league, true)) return Results.Forbid();
            var errors = new Dictionary<string, string[]>();
            int Parse(JsonElement value, string field)
            {
                if (value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out var score) && score >= 0) return score;
                errors[field] = ["Nhập số bàn thắng là số nguyên từ 0 đến 2147483647."];
                return 0;
            }
            var home = Parse(input.HomeScore, "homeScore");
            var away = Parse(input.AwayScore, "awayScore");
            if (errors.Count > 0) return Results.ValidationProblem(errors);

            await using var tx = await db.Database.BeginTransactionAsync();
            // Serialize initial insert and subsequent edits for this fixture.
            var match = await db.Set<Fixture>().FromSqlInterpolated(
                $"SELECT * FROM fixtures WHERE id={fixture} AND competition_id={league} FOR UPDATE").SingleOrDefaultAsync();
            if (match == null) return Results.NotFound();
            if (await db.Set<RefereeAssignment>().AnyAsync(a => a.FixtureId == fixture))
                return Results.ValidationProblem(new Dictionary<string, string[]> { ["result"] = ["Trận đã giao trọng tài. Hãy xác nhận biên bản tại Match Center."] });
            var result = await db.Set<FixtureResult>().SingleOrDefaultAsync(x => x.FixtureId == fixture);
            if (result == null)
            {
                result = new FixtureResult { FixtureId = fixture, CompetitionId = league };
                db.Add(result);
            }
            result.HomeScore = home;
            result.AwayScore = away;
            result.UpdatedBy = actor;
            result.UpdatedAt = DateTimeOffset.UtcNow;
            await db.SaveChangesAsync();
            var response = await Read(db, league, fixture, actor);
            await tx.CommitAsync();
            return response;
        });
    }

    private static async Task<IResult> Read(LeagueDb db, Guid league, Guid fixture, Guid actor)
    {
        var match = await db.Set<Fixture>().AsNoTracking().SingleOrDefaultAsync(x => x.Id == fixture && x.CompetitionId == league);
        if (match == null) return Results.NotFound();
        var teams = await db.Set<CompetitionTeam>().Where(x => x.Id == match.HomeTeamId || x.Id == match.AwayTeamId)
            .Select(x => new { x.Id, x.Team.Name }).ToDictionaryAsync(x => x.Id, x => x.Name);
        var result = await db.Set<FixtureResult>().AsNoTracking().SingleOrDefaultAsync(x => x.FixtureId == fixture);
        return Results.Ok(new
        {
            id = fixture,
            homeTeamName = teams[match.HomeTeamId],
            awayTeamName = teams[match.AwayTeamId],
            canEditResult = await ScheduleEndpoints.Allowed(db, actor, league, true) && !await db.Set<RefereeAssignment>().AnyAsync(a => a.FixtureId == fixture),
            result = result == null ? null : new { result.HomeScore, result.AwayScore }
        });
    }
}
