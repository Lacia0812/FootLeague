using System.Security.Claims;
using System.Text.Json;
using FootLeague.Application;
using FootLeague.Domain;
using FootLeague.Infrastructure;
using Microsoft.EntityFrameworkCore;

namespace FootLeague.Api;

internal static class TournamentEndpoints
{
    internal static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    internal sealed record Generate(List<Guid>? Seeds);
    internal sealed record Decision(int Group, List<Guid> Order, string Reason);

    internal static void MapTournaments(this WebApplication app)
    {
        var g = app.MapGroup("/competitions/{league:guid}/tournament").RequireAuthorization();
        g.MapGet("", async (Guid league, ClaimsPrincipal p, LeagueDb db) =>
        {
            var actor = Guid.Parse(p.FindFirstValue("sub")!);
            if (!await ScheduleEndpoints.Allowed(db, actor, league, false)) return Results.Forbid();
            var doc = await db.Set<TournamentDocument>().AsNoTracking().SingleOrDefaultAsync(d => d.CompetitionId == league);
            return doc == null ? Results.NotFound() : await View(db, league, actor, JsonSerializer.Deserialize<CupState>(doc.State, Json)!);
        });
        g.MapPost("/generate", (Guid league, Generate input, ClaimsPrincipal p, LeagueDb db) => Mutate(league, p, db, async (s, actor) =>
        {
            if (s.Seeds.Count > 0) return s;
            var teams = await Approved(db, league);
            var seeds = input.Seeds ?? teams.Select(t => t.Id).ToList();
            if (!seeds.Order().SequenceEqual(teams.Select(t => t.Id).Order())) throw new ArgumentException("Hạt giống phải gồm đúng tất cả đội đã duyệt, mỗi đội một lần.");
            var format = await db.Competitions.Where(c => c.Id == league).Select(c => c.FormatCode).SingleAsync();
            return TournamentEngine.Create(seeds, s.Options, format == "GROUP_KNOCKOUT");
        }));
        g.MapPost("/matches/{match:guid}/result", (Guid league, Guid match, CupScore score, ClaimsPrincipal p, LeagueDb db) => Mutate(league, p, db, async (s, actor) =>
        {
            var existing = s.Groups.SelectMany(x => x.Matches).Concat(s.Nodes.SelectMany(x => x.Matches)).SingleOrDefault(m => m.Id == match);
            if (existing == null) throw new ArgumentException("Không tìm thấy trận.");
            if (existing.Score != null && JsonSerializer.Serialize(existing.Score, Json) == JsonSerializer.Serialize(score, Json)) return s;
            TournamentEngine.Enter(s, match, score);
            if (s.Groups.Count > 0 && s.Nodes.Count > 0)
            {
                try { await Qualify(db, league, s); }
                catch (ArgumentException e) when (e.Message.Contains("chờ BTC phân xử"))
                { TournamentEngine.SuspendQualification(s); }
            }
            return s;
        }));
        g.MapPost("/qualify", (Guid league, ClaimsPrincipal p, LeagueDb db) => Mutate(league, p, db, async (s, actor) =>
        { if (s.Groups.Count == 0) throw new ArgumentException("Giải không có vòng bảng."); await Qualify(db, league, s); return s; }));
        g.MapPost("/decision", (Guid league, Decision input, ClaimsPrincipal p, LeagueDb db) => Mutate(league, p, db, async (s, actor) =>
        {
            if (input.Group < 0 || input.Group >= s.Groups.Count) throw new ArgumentException("Bảng không hợp lệ.");
            var group = s.Groups[input.Group];
            if (group.Matches.Any(m => m.Score == null)) throw new ArgumentException("Chưa hoàn tất vòng bảng.");
            var (teams, rules, criteria) = await Context(db, league, s);
            TournamentEngine.Decide(group, input.Order, input.Reason, actor, TournamentEngine.RawTable(group, teams, rules.PointsForWin, rules.PointsForDraw, rules.PointsForLoss, criteria));
            if (s.Nodes.Count > 0)
            {
                try { await Qualify(db, league, s); }
                catch (ArgumentException e) when (e.Message.Contains("chờ BTC phân xử"))
                { TournamentEngine.SuspendQualification(s); }
            }
            return s;
        }));
    }

    private static async Task<IResult> Mutate(Guid league, ClaimsPrincipal p, LeagueDb db, Func<CupState, Guid, Task<CupState>> change)
    {
        var actor = Guid.Parse(p.FindFirstValue("sub")!);
        if (!await ScheduleEndpoints.Allowed(db, actor, league, true)) return Results.Forbid();
        await using var tx = await db.Database.BeginTransactionAsync();
        await db.Database.ExecuteSqlInterpolatedAsync($"SELECT id FROM competitions WHERE id={league} FOR UPDATE");
        var doc = await db.Set<TournamentDocument>().SingleOrDefaultAsync(d => d.CompetitionId == league);
        if (doc == null) return Results.NotFound();
        try
        {
            var state = await change(JsonSerializer.Deserialize<CupState>(doc.State, Json)!, actor);
            doc.State = JsonSerializer.Serialize(state, Json);
            await db.SaveChangesAsync();
            var response = await View(db, league, actor, state);
            await tx.CommitAsync();
            return response;
        }
        catch (ArgumentException e)
        { return Results.ValidationProblem(new Dictionary<string, string[]> { ["tournament"] = [e.Message] }); }
    }
    private static Task<List<StandingTeam>> Approved(LeagueDb db, Guid league) => db.Set<CompetitionTeam>().Where(t => t.CompetitionId == league && t.RegistrationStatus == "APPROVED")
        .OrderBy(t => t.Id).Select(t => new StandingTeam(t.Id, t.Team.Name)).ToListAsync();
    private static async Task<(List<StandingTeam>, CompetitionRules, List<StandingCriterion>)> Context(LeagueDb db, Guid league, CupState state) =>
        (await db.Set<CompetitionTeam>().Where(t => t.CompetitionId == league &&
             (t.RegistrationStatus == "APPROVED" || state.Seeds.Contains(t.Id)))
             .Select(t => new StandingTeam(t.Id, t.Team.Name)).ToListAsync(),
         await db.Set<CompetitionRules>().SingleAsync(r => r.CompetitionId == league),
         await db.Set<CompetitionTiebreaker>().Where(t => t.CompetitionId == league).OrderBy(t => t.Priority).Select(t => new StandingCriterion(t.CriterionCode, t.Direction)).ToListAsync());
    private static async Task Qualify(LeagueDb db, Guid league, CupState state)
    {
        var (teams, rules, criteria) = await Context(db, league, state);
        TournamentEngine.Qualify(state, teams, rules.PointsForWin, rules.PointsForDraw, rules.PointsForLoss, criteria);
    }
    private static async Task<IResult> View(LeagueDb db, Guid league, Guid actor, CupState state)
    {
        var (teams, rules, criteria) = await Context(db, league, state);
        return Results.Ok(new { state, teams, approvedTeams = await Approved(db, league), canManage = await ScheduleEndpoints.Allowed(db, actor, league, true),
            tables = state.Groups.Select(g => TournamentEngine.Table(g, teams, rules.PointsForWin, rules.PointsForDraw, rules.PointsForLoss, criteria)) });
    }
}
