using System.Data;
using System.Security.Claims;
using FootLeague.Application;
using FootLeague.Domain;
using FootLeague.Infrastructure;
using Microsoft.EntityFrameworkCore;

namespace FootLeague.Api;

internal static class StandingsEndpoints
{
    internal static void MapStandings(this WebApplication app) =>
        app.MapGet("/competitions/{league:guid}/standings", async (Guid league, ClaimsPrincipal p, LeagueDb db) =>
        {
            var actor = Guid.Parse(p.FindFirstValue("sub")!);
            if (!await ScheduleEndpoints.Allowed(db, actor, league, false)) return Results.Forbid();
            await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.RepeatableRead);
            var rules = await db.Set<CompetitionRules>().AsNoTracking().SingleAsync(r => r.CompetitionId == league);
            var criteria = await db.Set<CompetitionTiebreaker>().AsNoTracking().Where(t => t.CompetitionId == league)
                .OrderBy(t => t.Priority).Select(t => new { t.CriterionCode, t.Direction }).ToListAsync();
            var fixtures = await db.Set<Fixture>().AsNoTracking().Where(f => f.CompetitionId == league).ToListAsync();
            var ids = fixtures.SelectMany(f => new[] { f.HomeTeamId, f.AwayTeamId }).Distinct().ToList();
            var teams = await db.Set<CompetitionTeam>().AsNoTracking().Where(t => t.CompetitionId == league && ids.Contains(t.Id))
                .Select(t => new StandingTeam(t.Id, t.Team.Name)).ToListAsync();
            var results = await db.Set<FixtureResult>().AsNoTracking().Where(r => r.CompetitionId == league).ToDictionaryAsync(r => r.FixtureId);
            var scores = fixtures.Where(f => results.ContainsKey(f.Id)).Select(f =>
                new StandingScore(f.HomeTeamId, f.AwayTeamId, results[f.Id].HomeScore, results[f.Id].AwayScore));
            var rows = Standings.Calculate(teams, scores, rules.PointsForWin, rules.PointsForDraw, rules.PointsForLoss,
                criteria.Select(c => new StandingCriterion(c.CriterionCode, c.Direction)).ToList());
            await tx.CommitAsync();
            return Results.Ok(new { rules.PointsForWin, rules.PointsForDraw, rules.PointsForLoss, tiebreakers = criteria, rows });
        }).RequireAuthorization();
}
