using System.Security.Claims;
using System.Text.Json;
using FootLeague.Application;
using FootLeague.Domain;
using FootLeague.Infrastructure;
using Microsoft.EntityFrameworkCore;

namespace FootLeague.Api;

internal sealed record PublicScore(int Home, int Away, int? ExtraHome = null, int? ExtraAway = null, int? PenaltyHome = null, int? PenaltyAway = null);
internal sealed record PublicTeam(Guid Id, string Name, string? LogoUrl = null);
internal sealed record PublicGame(Guid Id, Guid CompetitionId, string CompetitionName, Guid HomeId, string HomeName, Guid AwayId, string AwayName,
    int Round, int Leg, PublicScore? Score, DateTimeOffset? StartsAt, string? Venue, string? Group = null, DateTimeOffset? ResultUpdatedAt = null, CupAggregate? Aggregate = null);
internal sealed record PublicNode(int Round, int Position, string HomeSource, string AwaySource, Guid? Home, Guid? Away, Guid? Winner);
internal sealed record PublicGroup(string Name, List<StandingRow> Rows);
internal sealed record PublicLeague(Guid Id, string Name, string FormatCode, string Status, DateOnly StartsOn, DateOnly EndsOn,
    int TeamCount, DateTimeOffset? PublishedAt, List<PublicTeam> Teams, List<PublicGame> Matches, IReadOnlyList<StandingRow> Standings,
    List<PublicGroup> Groups, List<PublicNode> Bracket, Guid? Champion, string? CoverUrl = null);

internal static class PublicEndpoints
{
    internal sealed record PublishInput(bool Published);
    internal static void MapPublicPlatform(this WebApplication app)
    {
        app.MapGet("/me", async (ClaimsPrincipal p, LeagueDb db) =>
        {
            var id = Guid.Parse(p.FindFirstValue("sub")!);
            var user = await db.Users.AsNoTracking().Where(u => u.Id == id && u.Status == "ACTIVE")
                .Select(u => new { u.Id, u.Email, u.DisplayName, u.CanCreateCompetitions }).SingleOrDefaultAsync();
            if (user == null) return Results.Forbid();
            return Results.Ok(new { user.Id, user.Email, user.DisplayName, user.CanCreateCompetitions,
                roles = await db.RoleAssignments.AsNoTracking().Where(r => r.UserId == id).Select(r => new { r.CompetitionId, r.RoleCode }).ToListAsync() });
        }).RequireAuthorization();
        app.MapPost("/competitions/{league:guid}/publication", async (Guid league, PublishInput input, ClaimsPrincipal p, LeagueDb db) =>
        {
            var actor = Guid.Parse(p.FindFirstValue("sub")!);
            if (!await ScheduleEndpoints.Allowed(db, actor, league, true)) return Results.Forbid();
            await using var tx = await db.Database.BeginTransactionAsync();
            await db.Database.ExecuteSqlInterpolatedAsync($"SELECT id FROM competitions WHERE id={league} FOR UPDATE");
            var competition = await db.Competitions.SingleAsync(c => c.Id == league);
            if (input.Published)
            {
                var hasLeague = await db.Set<Fixture>().AnyAsync(f => f.CompetitionId == league);
                var doc = await db.Set<TournamentDocument>().AsNoTracking().SingleOrDefaultAsync(d => d.CompetitionId == league);
                var hasCup = doc != null && JsonSerializer.Deserialize<CupState>(doc.State, TournamentEndpoints.Json)!.Seeds.Count > 0;
                if (!hasLeague && !hasCup) return Results.ValidationProblem(new Dictionary<string, string[]> { ["publication"] = ["Tạo lịch hoặc nhánh đấu trước khi công bố."] });
                if (hasLeague && await db.Set<Fixture>().AnyAsync(f => f.CompetitionId == league && !db.Set<ScheduleAssignment>().Any(a => a.FixtureId == f.Id)))
                    return Results.ValidationProblem(new Dictionary<string, string[]> { ["publication"] = ["Xếp đủ sân/giờ cho toàn bộ lịch trước khi công bố lần đầu."] });
                competition.PublishedAt ??= DateTimeOffset.UtcNow;
                competition.Status = "PUBLISHED";
            }
            else { competition.PublishedAt = null; competition.Status = "DRAFT"; }
            await db.SaveChangesAsync(); await tx.CommitAsync();
            return Results.Ok(new { competition.Id, competition.PublishedAt, competition.Status });
        }).RequireAuthorization();
        app.MapGet("/public/competitions", async (LeagueDb db) =>
        {
            var ids = await db.Competitions.AsNoTracking().Where(c => c.PublishedAt != null && c.Status == "PUBLISHED").OrderByDescending(c => c.PublishedAt).Select(c => c.Id).ToListAsync();
            var result = new List<PublicLeague>();
            foreach (var id in ids) { var value = await Read(db, id); if (value != null) result.Add(value); }
            return Results.Ok(result);
        });
        app.MapGet("/public/competitions/{league:guid}", async (Guid league, LeagueDb db) =>
            await Read(db, league) is { } value ? Results.Ok(value) : Results.NotFound());
        app.MapGet("/public/matches/{match:guid}", async (Guid match, LeagueDb db) =>
        {
            var ids = await db.Competitions.AsNoTracking().Where(c => c.PublishedAt != null && c.Status == "PUBLISHED").Select(c => c.Id).ToListAsync();
            foreach (var id in ids) { var game = (await Read(db, id))?.Matches.FirstOrDefault(m => m.Id == match); if (game != null) return Results.Ok(game); }
            return Results.NotFound();
        });
    }

    // Public DTOs are an allowlist. Never serialize registrations, decisions or the internal cup document here.
    private static async Task<PublicLeague?> Read(LeagueDb db, Guid id)
    {
        await using var tx = await db.Database.BeginTransactionAsync(System.Data.IsolationLevel.RepeatableRead);
        var c = await db.Competitions.AsNoTracking().Include(c => c.Rules).SingleOrDefaultAsync(c => c.Id == id && c.PublishedAt != null && c.Status == "PUBLISHED");
        if (c == null) return null;
        var criteria = await db.Set<CompetitionTiebreaker>().AsNoTracking().Where(t => t.CompetitionId == id).OrderBy(t => t.Priority).Select(t => new StandingCriterion(t.CriterionCode, t.Direction)).ToListAsync();
        var names = await db.Set<CompetitionTeam>().AsNoTracking().Where(t => t.CompetitionId == id && t.RegistrationStatus == "APPROVED").Select(t => new PublicTeam(t.Id, t.Team.Name, null)).ToDictionaryAsync(t => t.Id);
        var matches = new List<PublicGame>(); var groups = new List<PublicGroup>(); var nodes = new List<PublicNode>(); Guid? champion = null;
        var teamIds = new HashSet<Guid>();
        if (c.FormatCode == "DOUBLE_ROUND_ROBIN")
        {
            var fixtures = await db.Set<Fixture>().AsNoTracking().Where(f => f.CompetitionId == id).ToListAsync();
            var assignments = await db.Set<ScheduleAssignment>().AsNoTracking().Where(a => a.CompetitionId == id).ToDictionaryAsync(a => a.FixtureId);
            var results = await db.Set<FixtureResult>().AsNoTracking().Where(r => r.CompetitionId == id).ToDictionaryAsync(r => r.FixtureId);
            foreach (var f in fixtures)
            {
                teamIds.Add(f.HomeTeamId); teamIds.Add(f.AwayTeamId);
                assignments.TryGetValue(f.Id, out var a); results.TryGetValue(f.Id, out var r);
                matches.Add(new(f.Id, id, c.Name, f.HomeTeamId, names[f.HomeTeamId].Name, f.AwayTeamId, names[f.AwayTeamId].Name,
                    f.RoundNumber, 1,
                    r == null ? null : new(r.HomeScore, r.AwayScore), a?.StartsAt, a?.VenueName, ResultUpdatedAt: r?.UpdatedAt));
            }
            var rounds = await db.Set<FixtureRound>().AsNoTracking().Where(r => r.CompetitionId == id).ToDictionaryAsync(r => r.Number);
            matches = matches.Select(m => m with { Leg = rounds[m.Round].Leg }).ToList();
        }
        else
        {
            var raw = await db.Set<TournamentDocument>().AsNoTracking().Where(d => d.CompetitionId == id).Select(d => d.State).SingleAsync();
            var state = JsonSerializer.Deserialize<CupState>(raw, TournamentEndpoints.Json)!;
            foreach (var team in await db.Set<CompetitionTeam>().AsNoTracking()
                .Where(t => t.CompetitionId == id && state.Seeds.Contains(t.Id))
                .Select(t => new PublicTeam(t.Id, t.Team.Name, null)).ToListAsync()) names.TryAdd(team.Id, team);
            teamIds.UnionWith(state.Seeds); champion = state.Champion;
            var standingTeams = names.Values.Select(t => new StandingTeam(t.Id, t.Name)).ToList();
            foreach (var group in state.Groups)
            {
                var table = TournamentEngine.Table(group, standingTeams, c.Rules.PointsForWin, c.Rules.PointsForDraw, c.Rules.PointsForLoss, criteria);
                groups.Add(new(group.Name, table));
            }
            foreach (var node in state.Nodes) nodes.Add(new(node.Round, node.Position, node.HomeSource, node.AwaySource, node.Home, node.Away, node.Winner));
            void Add(CupMatch m, string? group, CupAggregate? aggregate = null)
            {
                if (!names.ContainsKey(m.Home) || !names.ContainsKey(m.Away)) return;
                var s = m.Score;
                matches.Add(new(m.Id, id, c.Name, m.Home, names[m.Home].Name, m.Away, names[m.Away].Name, m.Round, m.Leg,
                    s == null ? null : new(s.Home, s.Away, s.ExtraHome, s.ExtraAway, s.PenaltyHome, s.PenaltyAway), null, null, group, Aggregate: aggregate));
            }
            foreach (var g in state.Groups) foreach (var m in g.Matches) Add(m, g.Name);
            foreach (var n in state.Nodes) foreach (var m in n.Matches) Add(m, "Loại trực tiếp", TournamentEngine.Aggregate(n));
        }
        var teams = teamIds.Where(names.ContainsKey).Select(t => names[t]).OrderBy(t => t.Name).ToList();
        IReadOnlyList<StandingRow> tableRows = c.FormatCode != "DOUBLE_ROUND_ROBIN" ? [] : Standings.Calculate(teams.Select(t => new StandingTeam(t.Id, t.Name)),
            matches.Where(m => m.Score != null).Select(m => new StandingScore(m.HomeId, m.AwayId, m.Score!.Home, m.Score.Away)), c.Rules.PointsForWin, c.Rules.PointsForDraw, c.Rules.PointsForLoss, criteria);
        var today = DateOnly.FromDateTime(DateTimeOffset.UtcNow.ToOffset(TimeSpan.FromHours(7)).DateTime);
        var status = champion != null || c.EndsOn < today ? "FINISHED" : c.StartsOn > today ? "UPCOMING" : "ONGOING";
        var output = new PublicLeague(c.Id, c.Name, c.FormatCode, status, c.StartsOn, c.EndsOn, teams.Count, c.PublishedAt, teams,
            matches.OrderBy(m => m.Round).ThenBy(m => m.Leg).ThenBy(m => m.Id).ToList(), tableRows, groups, nodes, champion);
        await tx.CommitAsync(); return output;
    }
}
