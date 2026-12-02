using System.Security.Claims;
using System.Text.Json;
using FootLeague.Application;
using FootLeague.Domain;
using FootLeague.Infrastructure;
using Microsoft.EntityFrameworkCore;

namespace FootLeague.Api;
internal static class MatchCenterEndpoints
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    internal sealed record AssignmentInput(Guid RefereeId);
    internal sealed record ReportWrite(int Version, ReportDocument? Document = null, string? Reason = null);
    private static Guid Actor(ClaimsPrincipal p) => Guid.Parse(p.FindFirstValue("sub")!);
    private static Task<bool> Referee(LeagueDb db, Guid actor, Guid league, Guid fixture) =>
        db.Set<RefereeAssignment>().AnyAsync(a => a.FixtureId == fixture && a.CompetitionId == league && a.RefereeId == actor &&
            db.Users.Any(u => u.Id == actor && u.Status == "ACTIVE") &&
            db.RoleAssignments.Any(r => r.UserId == actor && r.CompetitionId == league && r.RoleCode == "REFEREE"));
    private static IResult Invalid(string message) => Results.ValidationProblem(new Dictionary<string, string[]> { ["report"] = [message] });
    private static IResult Conflict() => Results.Conflict(new { title = "Biên bản đã thay đổi. Tải lại trước khi tiếp tục.", errors = new { report = new[] { "Biên bản đã thay đổi hoặc đã khóa. Tải lại để xem trạng thái mới nhất." } } });
    private static ReportDocument Parse(MatchReport r) => JsonSerializer.Deserialize<ReportDocument>(r.Document, Json)!;
    private static string Serialize(object value) => JsonSerializer.Serialize(value, Json);
    internal static void MapMatchCenter(this WebApplication app)
    {
        app.MapGet("/me/matches", async (ClaimsPrincipal p, LeagueDb db) =>
        {
            var actor = Actor(p);
            return Results.Ok(await (from a in db.Set<RefereeAssignment>()
                join f in db.Set<Fixture>() on a.FixtureId equals f.Id
                join c in db.Competitions on a.CompetitionId equals c.Id
                join h in db.Set<CompetitionTeam>() on f.HomeTeamId equals h.Id
                join v in db.Set<CompetitionTeam>() on f.AwayTeamId equals v.Id
                join r in db.Set<MatchReport>() on f.Id equals r.FixtureId
                where a.RefereeId == actor && db.Users.Any(u => u.Id == actor && u.Status == "ACTIVE") &&
                    db.RoleAssignments.Any(x => x.UserId == actor && x.CompetitionId == c.Id && x.RoleCode == "REFEREE")
                orderby a.AssignedAt descending
                select new { id = f.Id, competitionId = c.Id, competitionName = c.Name, homeName = h.Team.Name, awayName = v.Team.Name, r.Status }).ToListAsync());
        }).RequireAuthorization();
        app.MapGet("/competitions/{league:guid}/referees", async (Guid league, ClaimsPrincipal p, LeagueDb db) =>
            !await ScheduleEndpoints.Allowed(db, Actor(p), league, true) ? Results.Forbid() : Results.Ok(await
                db.Users.Where(u => u.Status == "ACTIVE" && db.RoleAssignments.Any(r => r.CompetitionId == league && r.UserId == u.Id && r.RoleCode == "REFEREE"))
                .Select(u => new { u.Id, name = u.DisplayName, u.Email }).ToListAsync())).RequireAuthorization();
        app.MapGet("/competitions/{league:guid}/match-statistics", async (Guid league, ClaimsPrincipal p, LeagueDb db) =>
        {
            if (!await ScheduleEndpoints.Allowed(db, Actor(p), league, false)) return Results.Forbid();
            return Results.Ok(await (from s in db.Set<MatchPlayerStatistic>() join member in db.Set<CompetitionTeamPlayer>() on s.PlayerId equals member.Id
                where s.CompetitionId == league
                group s by new { s.PlayerId, s.TeamId, member.FullName } into g
                select new { g.Key.PlayerId, g.Key.TeamId, g.Key.FullName, goals = g.Sum(x => x.Goals), ownGoals = g.Sum(x => x.OwnGoals),
                    assists = g.Sum(x => x.Assists), yellowCards = g.Sum(x => x.YellowCards), redCards = g.Sum(x => x.RedCards) }).ToListAsync());
        }).RequireAuthorization();
        var group = app.MapGroup("/competitions/{league:guid}/schedule/{fixture:guid}").RequireAuthorization();
        group.MapGet("/center", async (Guid league, Guid fixture, ClaimsPrincipal p, LeagueDb db) =>
            !await ScheduleEndpoints.Allowed(db, Actor(p), league, true) && !await Referee(db, Actor(p), league, fixture)
                ? Results.Forbid() : await Read(db, league, fixture, Actor(p)));
        group.MapPost("/referee", Assign);
        foreach (var action in new[] { "draft", "submit", "confirm", "return" })
            group.MapPost("/center/" + action, (Guid league, Guid fixture, ReportWrite input, ClaimsPrincipal p, LeagueDb db) => Write(db, league, fixture, Actor(p), action, input));
    }
    private static async Task<Fixture?> Lock(LeagueDb db, Guid league, Guid fixture) => await db.Set<Fixture>().FromSqlInterpolated(
        $"SELECT * FROM fixtures WHERE id={fixture} AND competition_id={league} FOR UPDATE").SingleOrDefaultAsync();
    private static void Audit(LeagueDb db, MatchReport report, Guid actor, string kind, string? reason = null, object? previousResult = null) =>
        db.Add(new MatchReportAction { FixtureId = report.FixtureId, ActorId = actor, Kind = kind, At = DateTimeOffset.UtcNow, Reason = reason,
            Snapshot = Serialize(new { report.Status, report.Version, document = Parse(report), previousResult }) });
    private static async Task<IResult> Assign(Guid league, Guid fixture, AssignmentInput input, ClaimsPrincipal p, LeagueDb db)
    {
        var actor = Actor(p);
        if (!await ScheduleEndpoints.Allowed(db, actor, league, true)) return Results.Forbid();
        await using var tx = await db.Database.BeginTransactionAsync();
        if (await Lock(db, league, fixture) == null) return Results.NotFound();
        if (!await db.Competitions.AnyAsync(c => c.Id == league && c.FormatCode == "DOUBLE_ROUND_ROBIN")) return Invalid("Match Center hiện chỉ hỗ trợ league.");
        if (!await db.Users.AnyAsync(u => u.Id == input.RefereeId && u.Status == "ACTIVE" && db.RoleAssignments.Any(r => r.UserId == u.Id && r.CompetitionId == league && r.RoleCode == "REFEREE")))
            return Invalid("Chọn trọng tài đã được cấp quyền của giải này.");
        var assignment = await db.Set<RefereeAssignment>().SingleOrDefaultAsync(a => a.FixtureId == fixture);
        if (assignment != null && assignment.RefereeId != input.RefereeId) return Invalid("Trận đã được phân công. Đợt này chưa hỗ trợ đổi trọng tài.");
        if (assignment == null)
        {
            db.Add(new RefereeAssignment { FixtureId = fixture, CompetitionId = league, RefereeId = input.RefereeId, AssignedBy = actor, AssignedAt = DateTimeOffset.UtcNow });
            var report = new MatchReport { FixtureId = fixture, Document = Serialize(new ReportDocument()) };
            db.Add(report); Audit(db, report, actor, "ASSIGN"); await db.SaveChangesAsync();
        }
        var response = await Read(db, league, fixture, actor); await tx.CommitAsync(); return response;
    }
    private static Task<List<CompetitionTeamPlayer>> Roster(LeagueDb db, Fixture f) => db.Set<CompetitionTeamPlayer>()
        .Where(p => p.CompetitionId == f.CompetitionId && (p.CompetitionTeamId == f.HomeTeamId || p.CompetitionTeamId == f.AwayTeamId) &&
            db.Set<CompetitionTeam>().Any(t => t.Id == p.CompetitionTeamId && t.RegistrationStatus == "APPROVED"))
        .OrderBy(p => p.FullName).ThenBy(p => p.Id).ToListAsync();
    private static async Task<IResult> Write(LeagueDb db, Guid league, Guid fixture, Guid actor, string action, ReportWrite input)
    {
        await using var tx = await db.Database.BeginTransactionAsync();
        var f = await Lock(db, league, fixture); if (f == null) return Results.NotFound();
        var refereeAction = action is "draft" or "submit";
        if (refereeAction ? !await Referee(db, actor, league, fixture) : !await ScheduleEndpoints.Allowed(db, actor, league, true)) return Results.Forbid();
        var report = await db.Set<MatchReport>().SingleOrDefaultAsync(r => r.FixtureId == fixture);
        if (report == null) return Invalid("Trận chưa được phân công trọng tài.");
        if (action == "confirm" && report.Status == "CONFIRMED") { var response = await Read(db, league, fixture, actor); await tx.CommitAsync(); return response; }
        if (action == "submit" && report.Status == "PENDING" && input.Document != null && Serialize(Parse(report)) == Serialize(input.Document))
        { var response = await Read(db, league, fixture, actor); await tx.CommitAsync(); return response; }
        if (report.Version != input.Version || (refereeAction ? report.Status != "DRAFT" : report.Status != "PENDING")) return Conflict();
        if (action == "return" && (string.IsNullOrWhiteSpace(input.Reason) || input.Reason.Trim().Length > 1000)) return Invalid("Nhập lý do trả lại từ 1–1.000 ký tự.");
        try
        {
            var doc = refereeAction ? input.Document ?? throw new ArgumentException("Thiếu nội dung biên bản.") : Parse(report);
            var roster = await Roster(db, f);
            var totals = MatchReportRules.Evaluate(doc, f.HomeTeamId, f.AwayTeamId, roster.Select(p => new ReportPlayer(p.Id, p.CompetitionTeamId)).ToList(), action is "submit" or "confirm");
            var now = DateTimeOffset.UtcNow; object? oldResult = null;
            if (refereeAction)
            {
                report.Document = Serialize(doc); report.HomeScore = totals.Home; report.AwayScore = totals.Away;
                report.EditedBy = actor; report.EditedAt = now;
                if (action == "submit") { report.Status = "PENDING"; report.SubmittedBy = actor; report.SubmittedAt = now; }
            }
            else if (action == "return")
            {
                report.Status = "DRAFT"; report.ReturnReason = input.Reason!.Trim(); report.ReturnedBy = actor; report.ReturnedAt = now;
            }
            else
            {
                var result = await db.Set<FixtureResult>().SingleOrDefaultAsync(r => r.FixtureId == fixture);
                if (result == null) { result = new FixtureResult { FixtureId = fixture, CompetitionId = league }; db.Add(result); }
                else oldResult = new { result.HomeScore, result.AwayScore, result.UpdatedBy, result.UpdatedAt };
                result.HomeScore = totals.Home; result.AwayScore = totals.Away; result.UpdatedBy = actor; result.UpdatedAt = now;
                report.HomeScore = totals.Home; report.AwayScore = totals.Away;
                report.Status = "CONFIRMED"; report.ConfirmedBy = actor; report.ConfirmedAt = now;
                foreach (var s in totals.Players) db.Add(new MatchPlayerStatistic { FixtureId = fixture, CompetitionId = league, PlayerId = s.PlayerId, TeamId = s.TeamId,
                    Goals = s.Goals, OwnGoals = s.OwnGoals, Assists = s.Assists, YellowCards = s.YellowCards, RedCards = s.RedCards });
            }
            report.Version++; Audit(db, report, actor, action.ToUpperInvariant(), input.Reason, oldResult);
            await db.SaveChangesAsync(); var response = await Read(db, league, fixture, actor); await tx.CommitAsync(); return response;
        }
        catch (ArgumentException e) { return Invalid(e.Message); }
    }
    private static async Task<IResult> Read(LeagueDb db, Guid league, Guid fixture, Guid actor)
    {
        await using var snapshot = db.Database.CurrentTransaction == null
            ? await db.Database.BeginTransactionAsync(System.Data.IsolationLevel.RepeatableRead) : null;
        var f = await db.Set<Fixture>().AsNoTracking().SingleOrDefaultAsync(f => f.Id == fixture && f.CompetitionId == league);
        if (f == null) return Results.NotFound();
        var names = await db.Set<CompetitionTeam>().Where(t => t.Id == f.HomeTeamId || t.Id == f.AwayTeamId).Select(t => new { t.Id, t.Team.Name }).ToDictionaryAsync(t => t.Id, t => t.Name);
        var r = await db.Set<MatchReport>().AsNoTracking().SingleOrDefaultAsync(r => r.FixtureId == fixture);
        var assignment = await db.Set<RefereeAssignment>().AsNoTracking().SingleOrDefaultAsync(a => a.FixtureId == fixture);
        var manage = await ScheduleEndpoints.Allowed(db, actor, league, true);
        var edit = await Referee(db, actor, league, fixture) && r?.Status == "DRAFT";
        var players = await Roster(db, f);
        var history = await (from a in db.Set<MatchReportAction>() join u in db.Users on a.ActorId equals u.Id where a.FixtureId == fixture orderby a.At
            select new { a.Kind, a.ActorId, actorName = u.DisplayName, a.At, a.Reason, a.Snapshot }).ToListAsync();
        var response = Results.Ok(new { id = fixture, competitionId = league, homeId = f.HomeTeamId, awayId = f.AwayTeamId, homeName = names[f.HomeTeamId], awayName = names[f.AwayTeamId],
            canAssign = manage && assignment == null, canEdit = edit, canSubmit = edit, canConfirm = manage && r?.Status == "PENDING", canReturn = manage && r?.Status == "PENDING",
            refereeId = assignment?.RefereeId, report = r == null ? null : new { r.Status, r.Version, document = Parse(r), score = new { home = r.HomeScore, away = r.AwayScore },
                r.ReturnReason, r.EditedBy, r.EditedAt, r.SubmittedBy, r.SubmittedAt, r.ReturnedBy, r.ReturnedAt, r.ConfirmedBy, r.ConfirmedAt },
            officialResult = await db.Set<FixtureResult>().Where(s => s.FixtureId == fixture).Select(s => new { home = s.HomeScore, away = s.AwayScore }).SingleOrDefaultAsync(),
            players = players.Select(p => new { p.Id, teamId = p.CompetitionTeamId, p.FullName }),
            statistics = await (from s in db.Set<MatchPlayerStatistic>() join p in db.Set<CompetitionTeamPlayer>() on s.PlayerId equals p.Id
                where s.FixtureId == fixture select new { s.PlayerId, p.FullName, s.Goals, s.OwnGoals, s.Assists, s.YellowCards, s.RedCards }).ToListAsync(),
            history = history.Select(a => new { a.Kind, a.ActorId, a.actorName, a.At, a.Reason, snapshot = JsonSerializer.Deserialize<JsonElement>(a.Snapshot) }) });
        if (snapshot != null) await snapshot.CommitAsync();
        return response;
    }
}
