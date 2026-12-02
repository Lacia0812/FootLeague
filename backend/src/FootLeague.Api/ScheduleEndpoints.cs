using System.Security.Claims;
using System.Globalization;
using System.Text;
using FootLeague.Application;
using FootLeague.Domain;
using FootLeague.Infrastructure;
using Microsoft.EntityFrameworkCore;

namespace FootLeague.Api;

internal static class ScheduleEndpoints
{
    internal sealed record AssignmentInput(string? VenueName, string? LocalDate, string? LocalTime);
    private static Guid Actor(ClaimsPrincipal p) => Guid.Parse(p.FindFirstValue("sub")!);
    internal static Task<bool> Allowed(LeagueDb db, Guid actor, Guid league, bool write) =>
        db.RoleAssignments.AnyAsync(r => r.UserId == actor && r.CompetitionId == league &&
            (r.RoleCode == "ORGANIZER" || (!write && r.RoleCode == "TEAM_MANAGER")) &&
            db.Users.Any(u => u.Id == actor && u.Status == "ACTIVE"));

    internal static void MapSchedules(this WebApplication app)
    {
        var group = app.MapGroup("/competitions/{league:guid}/schedule").RequireAuthorization();
        group.MapResults();
        group.MapPost("/{fixture:guid}/assignment", SaveAssignment);
        group.MapGet("", async (Guid league, ClaimsPrincipal p, LeagueDb db) =>
            await Allowed(db, Actor(p), league, false) ? await Read(db, league, Actor(p)) : Results.Forbid());
        group.MapPost("", async (Guid league, ClaimsPrincipal p, LeagueDb db) =>
        {
            var actor = Actor(p);
            if (!await Allowed(db, actor, league, true)) return Results.Forbid();
            if (await db.Competitions.AnyAsync(c => c.Id == league && c.FormatCode != "DOUBLE_ROUND_ROBIN"))
                return Results.ValidationProblem(new Dictionary<string, string[]> { ["format"] = ["Dùng Bảng đấu/Nhánh đấu cho thể thức này."] });
            await using var tx = await db.Database.BeginTransactionAsync();
            // All generators for this competition serialize before checking existence.
            await db.Database.ExecuteSqlInterpolatedAsync($"SELECT id FROM competitions WHERE id={league} FOR UPDATE");
            if (!await db.Set<FixtureSchedule>().AnyAsync(x => x.CompetitionId == league))
            {
                var teams = await db.Set<CompetitionTeam>().Where(x => x.CompetitionId == league && x.RegistrationStatus == "APPROVED")
                    .OrderBy(x => x.Id).Select(x => x.Id).ToListAsync();
                if (teams.Count < 2)
                    return Results.ValidationProblem(new Dictionary<string, string[]> { ["teams"] = [$"Cần ít nhất 2 đội đã duyệt. Hiện có {teams.Count} đội đã duyệt."] });
                db.Add(new FixtureSchedule { CompetitionId = league, CreatedBy = actor, CreatedAt = DateTimeOffset.UtcNow, TeamCount = teams.Count });
                foreach (var r in DoubleRoundRobin.Generate(teams))
                {
                    db.Add(new FixtureRound { CompetitionId = league, Number = r.Number, Leg = r.Leg, ByeTeamId = r.ByeTeamId });
                    foreach (var m in r.Matches)
                        db.Add(new Fixture { Id = Guid.NewGuid(), CompetitionId = league, RoundNumber = r.Number, HomeTeamId = m.HomeTeamId, AwayTeamId = m.AwayTeamId });
                }
                await db.SaveChangesAsync();
            }
            await tx.CommitAsync();
            return await Read(db, league, actor);
        });
    }

    private static async Task<IResult> SaveAssignment(Guid league, Guid fixture, AssignmentInput input, ClaimsPrincipal p, LeagueDb db)
    {
        if (!await Allowed(db, Actor(p), league, true)) return Results.Forbid();
        var errors = new Dictionary<string, string[]>();
        var venue = string.Join(" ", (input.VenueName ?? "").Normalize(NormalizationForm.FormC).Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        if (venue.Length is < 1 or > 150) errors["venueName"] = ["Nhập tên sân từ 1 đến 150 ký tự."];
        if (!DateOnly.TryParseExact(input.LocalDate, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date))
            errors["localDate"] = ["Nhập ngày hợp lệ theo dạng YYYY-MM-DD."];
        if (!TimeOnly.TryParseExact(input.LocalTime, "HH:mm", CultureInfo.InvariantCulture, DateTimeStyles.None, out var time))
            errors["localTime"] = ["Nhập giờ Việt Nam theo dạng HH:mm."];
        if (errors.Count > 0) return Results.ValidationProblem(errors);
        var startsAt = new DateTimeOffset(date.ToDateTime(time), TimeSpan.FromHours(7)).ToUniversalTime();
        var key = venue.ToUpperInvariant();
        await using var tx = await db.Database.BeginTransactionAsync();
        await db.Database.ExecuteSqlInterpolatedAsync($"SELECT id FROM competitions WHERE id={league} FOR UPDATE");
        var match = await db.Set<Fixture>().SingleOrDefaultAsync(x => x.Id == fixture && x.CompetitionId == league);
        if (match == null) return Results.NotFound();
        var conflicts = from a in db.Set<ScheduleAssignment>()
                        join f in db.Set<Fixture>() on a.FixtureId equals f.Id
                        where a.CompetitionId == league && a.FixtureId != fixture && a.StartsAt == startsAt
                        select new { a.VenueKey, f.HomeTeamId, f.AwayTeamId };
        if (await conflicts.AnyAsync(x => x.VenueKey == key))
            errors["venueName"] = ["Sân này đã có trận khác bắt đầu cùng giờ trong giải."];
        if (await conflicts.AnyAsync(x => x.HomeTeamId == match.HomeTeamId || x.AwayTeamId == match.HomeTeamId ||
            x.HomeTeamId == match.AwayTeamId || x.AwayTeamId == match.AwayTeamId))
            errors["localTime"] = ["Một đội của trận này đã có trận khác bắt đầu cùng giờ trong giải."];
        if (errors.Count > 0) return Results.ValidationProblem(errors);
        var assignment = await db.Set<ScheduleAssignment>().SingleOrDefaultAsync(x => x.FixtureId == fixture);
        if (assignment == null)
        {
            assignment = new ScheduleAssignment { FixtureId = fixture, CompetitionId = league, VenueName = venue, VenueKey = key };
            db.Add(assignment);
        }
        assignment.VenueName = venue;
        assignment.VenueKey = key;
        assignment.StartsAt = startsAt;
        await db.SaveChangesAsync();
        await tx.CommitAsync();
        return Results.Ok(new { id = fixture });
    }

    private static async Task<IResult> Read(LeagueDb db, Guid league, Guid actor)
    {
        // Read the committed header first: a concurrent creation is either absent or complete.
        var schedule = await db.Set<FixtureSchedule>().AsNoTracking().SingleOrDefaultAsync(x => x.CompetitionId == league);
        var approved = await db.Set<CompetitionTeam>().Where(x => x.CompetitionId == league && x.RegistrationStatus == "APPROVED")
            .OrderBy(x => x.Team.Name).ThenBy(x => x.Id).Select(x => new { x.Id, x.Team.Name }).ToListAsync();
        var names = approved.ToDictionary(x => x.Id, x => x.Name);
        var rounds = schedule == null ? [] : await db.Set<FixtureRound>().Where(x => x.CompetitionId == league).OrderBy(x => x.Number).ToListAsync();
        var matches = schedule == null ? [] : await db.Set<Fixture>().Where(x => x.CompetitionId == league).OrderBy(x => x.Id).ToListAsync();
        var assignments = await db.Set<ScheduleAssignment>().Where(x => x.CompetitionId == league).ToDictionaryAsync(x => x.FixtureId);
        var results = await db.Set<FixtureResult>().AsNoTracking().Where(x => x.CompetitionId == league).ToDictionaryAsync(x => x.FixtureId);
        var reported = await db.Set<RefereeAssignment>().Where(x => x.CompetitionId == league).Select(x => x.FixtureId).ToListAsync();
        return Results.Ok(new
        {
            generated = schedule != null,
            canGenerate = await Allowed(db, actor, league, true),
            canAssign = await Allowed(db, actor, league, true),
            canEditResult = await Allowed(db, actor, league, true),
            approvedTeams = approved,
            teamCount = schedule?.TeamCount ?? approved.Count,
            rounds = rounds.Select(r => new
            {
                r.Number, r.Leg, r.ByeTeamId,
                byeTeamName = r.ByeTeamId is Guid bye ? names[bye] : null,
                matches = matches.Where(m => m.RoundNumber == r.Number).Select(m => new
                {
                    m.Id, m.HomeTeamId, m.AwayTeamId,
                    requiresReport = reported.Contains(m.Id),
                    homeTeamName = names[m.HomeTeamId], awayTeamName = names[m.AwayTeamId],
                    result = results.TryGetValue(m.Id, out var score) ? new { score.HomeScore, score.AwayScore } : null,
                    assignment = assignments.TryGetValue(m.Id, out var a) ? new
                    {
                        a.VenueName,
                        localDate = a.StartsAt.ToOffset(TimeSpan.FromHours(7)).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
                        localTime = a.StartsAt.ToOffset(TimeSpan.FromHours(7)).ToString("HH:mm", CultureInfo.InvariantCulture)
                    } : null
                })
            })
        });
    }
}
