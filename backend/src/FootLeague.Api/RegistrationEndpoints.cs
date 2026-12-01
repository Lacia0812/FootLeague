using System.Security.Claims;
using FootLeague.Domain;
using FootLeague.Infrastructure;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace FootLeague.Api;

internal static class RegistrationEndpoints
{
    internal sealed record TeamInput(Guid Id, string? Name);
    internal sealed record MemberInput(string? PlayerCode, string? FullName);
    internal sealed record Decision(bool Approve, string? Reason);
    private static Guid Actor(ClaimsPrincipal p) => Guid.Parse(p.FindFirstValue("sub")!);
    private static Task<bool> HasRole(LeagueDb db, Guid actor, Guid league, string role) =>
        db.RoleAssignments.AnyAsync(r => r.UserId == actor && r.CompetitionId == league && r.RoleCode == role &&
            db.Users.Any(u => u.Id == actor && u.Status == "ACTIVE"));
    private static IResult Invalid(string field, string message) =>
        Results.ValidationProblem(new Dictionary<string, string[]> { [field] = [message] });

    internal static void MapRegistrations(this WebApplication app)
    {
        var group = app.MapGroup("/competitions/{league:guid}/teams").RequireAuthorization();
        group.MapPost("", Create);
        group.MapGet("", async (Guid league, ClaimsPrincipal p, LeagueDb db) =>
        {
            var actor = Actor(p);
            var manager = await HasRole(db, actor, league, "TEAM_MANAGER");
            var reviewer = await HasRole(db, actor, league, "ORGANIZER");
            if (!manager && !reviewer) return Results.Forbid();
            return Results.Ok(await db.Set<CompetitionTeam>().Where(e => e.CompetitionId == league &&
                ((manager && e.Team.CreatedBy == actor) || (reviewer && e.RegistrationStatus != "DRAFT")))
                .OrderBy(e => e.Team.Name).ThenBy(e => e.Id).Select(e => new { e.Id, e.Team.Name, e.RegistrationStatus, count = e.Players.Count }).ToListAsync());
        });
        group.MapGet("/{id:guid}", async (Guid league, Guid id, ClaimsPrincipal p, LeagueDb db) =>
        {
            var actor = Actor(p);
            var manager = await HasRole(db, actor, league, "TEAM_MANAGER");
            var reviewer = await HasRole(db, actor, league, "ORGANIZER");
            var item = await db.Set<CompetitionTeam>().Where(e => e.CompetitionId == league && e.Id == id &&
                ((manager && e.Team.CreatedBy == actor) || (reviewer && e.RegistrationStatus != "DRAFT")))
                .Select(e => new
                {
                    e.Id,
                    e.Team.Name,
                    e.RegistrationStatus,
                    e.SubmittedAt,
                    e.RejectionReason,
                    canEdit = manager && e.Team.CreatedBy == actor && e.RegistrationStatus == "DRAFT",
                    canReview = reviewer && e.RegistrationStatus == "PENDING",
                    players = e.Players.OrderBy(m => m.Player.IdentityCode).Select(m => new { m.Id, playerCode = m.Player.IdentityCode, m.FullName }).ToArray()
                }).SingleOrDefaultAsync();
            return item == null ? Results.NotFound() : Results.Ok(item);
        });
        group.MapPost("/{id:guid}/players/{member:guid}", (Guid league, Guid id, Guid member, MemberInput input, ClaimsPrincipal p, LeagueDb db) =>
            Change(db, Actor(p), league, id, false, (entry) => SaveMember(db, entry, member, input)));
        group.MapPost("/{id:guid}/players/{member:guid}/remove", (Guid league, Guid id, Guid member, ClaimsPrincipal p, LeagueDb db) =>
            Change(db, Actor(p), league, id, false, async entry =>
            {
                if (entry.RegistrationStatus != "DRAFT") return Locked();
                var row = await db.Set<CompetitionTeamPlayer>().SingleOrDefaultAsync(x => x.Id == member && x.CompetitionTeamId == id);
                if (row != null) db.Remove(row);
                return Results.Ok(new { id });
            }));
        group.MapPost("/{id:guid}/submit", (Guid league, Guid id, ClaimsPrincipal p, LeagueDb db) =>
            Change(db, Actor(p), league, id, false, async entry =>
            {
                if (entry.SubmittedAt != null) return Results.Ok(new { entry.RegistrationStatus });
                var count = await db.Set<CompetitionTeamPlayer>().CountAsync(x => x.CompetitionTeamId == id);
                var rules = await db.Set<CompetitionRules>().SingleAsync(x => x.CompetitionId == league);
                if (count < rules.MinPlayersPerTeam || count > rules.MaxPlayersPerTeam)
                {
                    var fix = count < rules.MinPlayersPerTeam ? $"thêm {rules.MinPlayersPerTeam - count}" : $"bớt {count - rules.MaxPlayersPerTeam}";
                    return Invalid("count", $"Hiện có {count} cầu thủ. Cần {fix} cầu thủ để gửi duyệt.");
                }
                entry.RegistrationStatus = "PENDING";
                entry.SubmittedAt = DateTimeOffset.UtcNow;
                return Results.Ok(new { entry.RegistrationStatus });
            }));
        group.MapPost("/{id:guid}/decision", (Guid league, Guid id, Decision input, ClaimsPrincipal p, LeagueDb db) =>
            Change(db, Actor(p), league, id, true, entry =>
            {
                IResult Decide()
                {
                    if (entry.RegistrationStatus != "PENDING") return Invalid("status", "Chỉ xét duyệt hồ sơ đang chờ.");
                    if (!input.Approve && (string.IsNullOrWhiteSpace(input.Reason) || input.Reason.Trim().Length > 1000))
                        return Invalid("reason", "Nhập lý do từ chối từ 1 đến 1000 ký tự.");
                    entry.RegistrationStatus = input.Approve ? "APPROVED" : "REJECTED";
                    entry.DecidedBy = Actor(p);
                    entry.DecidedAt = DateTimeOffset.UtcNow;
                    entry.RejectionReason = input.Approve ? null : input.Reason!.Trim();
                    return Results.Ok(new { entry.RegistrationStatus });
                }
                return Task.FromResult(Decide());
            }));
    }

    private static async Task<IResult> Create(Guid league, TeamInput input, ClaimsPrincipal p, LeagueDb db)
    {
        var actor = Actor(p);
        if (!await HasRole(db, actor, league, "TEAM_MANAGER")) return Results.Forbid();
        if (input.Id == Guid.Empty || string.IsNullOrWhiteSpace(input.Name) || input.Name.Trim().Length > 150)
            return Invalid("name", "Nhập tên đội từ 1 đến 150 ký tự.");
        await using var tx = await db.Database.BeginTransactionAsync();
        await db.Database.ExecuteSqlInterpolatedAsync($"SELECT id FROM competitions WHERE id={league} FOR UPDATE");
        var existing = await db.Set<CompetitionTeam>().Include(x => x.Team).SingleOrDefaultAsync(x => x.Id == input.Id);
        if (existing != null) return existing.CompetitionId == league && existing.Team.CreatedBy == actor && existing.Team.Name == input.Name.Trim()
            ? Results.Ok(new { existing.Id }) : Invalid("name", "Mã hồ sơ đã được sử dụng.");
        var entry = new CompetitionTeam { Id = input.Id, CompetitionId = league, Team = new Team { Name = input.Name.Trim(), CreatedBy = actor } };
        db.Add(entry);
        await db.SaveChangesAsync();
        await tx.CommitAsync();
        return Results.Ok(new { entry.Id });
    }

    private static IResult Locked() => Invalid("status", "Danh sách đã gửi duyệt và đã khóa.");
    private static async Task<IResult> Change(LeagueDb db, Guid actor, Guid league, Guid id, bool review, Func<CompetitionTeam, Task<IResult>> action)
    {
        if (!await HasRole(db, actor, league, review ? "ORGANIZER" : "TEAM_MANAGER")) return Results.Forbid();
        await using var tx = await db.Database.BeginTransactionAsync();
        var entry = await db.Set<CompetitionTeam>().FromSqlInterpolated(
            $"SELECT * FROM competition_teams WHERE id={id} AND competition_id={league} FOR UPDATE").SingleOrDefaultAsync();
        if (entry == null) return Results.NotFound();
        if (!review && !await db.Set<Team>().AnyAsync(t => t.Id == entry.TeamId && t.CreatedBy == actor)) return Results.Forbid();
        var result = await action(entry);
        if (result is IStatusCodeHttpResult { StatusCode: >= 400 }) return result;
        try
        {
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return result;
        }
        catch (DbUpdateException ex) when (ex.InnerException is PostgresException { ConstraintName: "uq_league_player" })
        {
            return Invalid("playerCode", "Mã cầu thủ đã được đăng ký trong giải này.");
        }
    }

    private static async Task<IResult> SaveMember(LeagueDb db, CompetitionTeam entry, Guid member, MemberInput input)
    {
        if (entry.RegistrationStatus != "DRAFT") return Locked();
        var code = input.PlayerCode?.Trim().ToUpperInvariant();
        if (string.IsNullOrEmpty(code) || code.Length > 50) return Invalid("playerCode", "Nhập mã cầu thủ từ 1 đến 50 ký tự.");
        if (string.IsNullOrWhiteSpace(input.FullName) || input.FullName.Trim().Length > 150) return Invalid("fullName", "Nhập họ tên từ 1 đến 150 ký tự.");
        var row = await db.Set<CompetitionTeamPlayer>().SingleOrDefaultAsync(x => x.Id == member);
        if (row != null && row.CompetitionTeamId != entry.Id) return Results.Forbid();
        await db.Database.ExecuteSqlInterpolatedAsync($"INSERT INTO players (id,identity_code) VALUES ({Guid.NewGuid()},{code}) ON CONFLICT (identity_code) DO NOTHING");
        var playerId = await db.Set<Player>().Where(x => x.IdentityCode == code).Select(x => x.Id).SingleAsync();
        if (row == null)
        {
            row = new CompetitionTeamPlayer { Id = member, CompetitionTeamId = entry.Id, CompetitionId = entry.CompetitionId, FullName = input.FullName.Trim() };
            db.Add(row);
        }
        row.PlayerId = playerId;
        row.FullName = input.FullName.Trim();
        return Results.Ok(new { row.Id });
    }
}
