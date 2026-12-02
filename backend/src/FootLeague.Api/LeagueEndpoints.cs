using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using FootLeague.Application;
using FootLeague.Domain;
using FootLeague.Infrastructure;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;

namespace FootLeague.Api;

internal static class LeagueEndpoints
{
    internal const string Issuer = "FootLeague";
    internal const string Audience = "FootLeague.Android";
    internal sealed record Login(string? Email, string? Password);

    internal static async Task SeedDemo(LeagueDb db, string? password)
    {
        const string email = "btc@footleague.test";
        if (await db.Users.AnyAsync(x => x.Email == email)) return;
        if (string.IsNullOrEmpty(password) || password.Length < 12)
            throw new InvalidOperationException("Đặt FOOTLEAGUE_DEMO_PASSWORD (ít nhất 12 ký tự).");
        var user = new User { Email = email, DisplayName = "Ban tổ chức", PasswordHash = "", CanCreateCompetitions = true };
        user.PasswordHash = new PasswordHasher<User>().HashPassword(user, password);
        db.Users.Add(user);
        await db.SaveChangesAsync();
    }

    internal static async Task GrantManager(LeagueDb db, string roleCode = "TEAM_MANAGER")
    {
        if (!Guid.TryParse(Environment.GetEnvironmentVariable("FOOTLEAGUE_LEAGUE_ID"), out var league) ||
            !await db.Competitions.AnyAsync(c => c.Id == league)) throw new InvalidOperationException("Chọn mã giải hiện có.");
        var email = Environment.GetEnvironmentVariable(roleCode == "REFEREE" ? "FOOTLEAGUE_REFEREE_EMAIL" : "FOOTLEAGUE_MANAGER_EMAIL")?.Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(email)) throw new InvalidOperationException("Thiếu email HLV.");
        var user = await db.Users.SingleOrDefaultAsync(u => u.Email == email);
        if (user == null)
        {
            var password = Environment.GetEnvironmentVariable("FOOTLEAGUE_DEMO_PASSWORD");
            if (string.IsNullOrEmpty(password) || password.Length < 12) throw new InvalidOperationException("Nhập mật khẩu ít nhất 12 ký tự.");
            user = new User { Id = Guid.NewGuid(), DisplayName = roleCode == "REFEREE" ? "Trọng tài" : "HLV", Email = email, PasswordHash = "" };
            user.PasswordHash = new PasswordHasher<User>().HashPassword(user, password);
            db.Add(user);
        }
        if (!await db.RoleAssignments.AnyAsync(r => r.UserId == user.Id && r.CompetitionId == league && r.RoleCode == roleCode))
            db.Add(new RoleAssignment { UserId = user.Id, CompetitionId = league, RoleCode = roleCode });
        await db.SaveChangesAsync();
    }

    internal static void MapLeagues(this WebApplication app, SymmetricSecurityKey key)
    {
        app.MapPost("/auth/login", async (Login login, LeagueDb db) =>
        {
            var email = login.Email?.Trim().ToLowerInvariant();
            var user = await db.Users.SingleOrDefaultAsync(x => x.Email == email && x.Status == "ACTIVE");
            if (user == null || string.IsNullOrEmpty(login.Password) || new PasswordHasher<User>().VerifyHashedPassword(user, user.PasswordHash, login.Password) == PasswordVerificationResult.Failed)
                return Results.Unauthorized();
            var token = new JwtSecurityToken(Issuer, Audience, [new Claim("sub", user.Id.ToString())],
                expires: DateTime.UtcNow.AddHours(2), signingCredentials: new SigningCredentials(key, SecurityAlgorithms.HmacSha256));
            return Results.Ok(new { accessToken = new JwtSecurityTokenHandler().WriteToken(token) });
        });
        var group = app.MapGroup("/competitions").RequireAuthorization();
        group.MapPost("", async (CreateLeague input, ClaimsPrincipal principal, LeagueDb db) =>
        {
            var id = UserId(principal);
            if (!await db.Users.AnyAsync(x => x.Id == id && x.CanCreateCompetitions && x.Status == "ACTIVE"))
                return Results.Forbid();
            var errors = input.Validate(out var start, out var end);
            if (errors.Count > 0) return Results.ValidationProblem(errors);
            var league = new Competition
            {
                Id = Guid.NewGuid(),
                Name = input.Name!.Trim(),
                StartsOn = start,
                EndsOn = end,
                CreatedBy = id,
                FormatCode = input.FormatCode,
                Rules = new() { MatchDurationMinutes = (short)input.MatchDurationMinutes, SlotBufferMinutes = (short)input.SlotBufferMinutes, MinimumRestMinutes = input.MinimumRestMinutes }
            };
            db.Add(league);
            if (input.FormatCode != "DOUBLE_ROUND_ROBIN") db.Add(new TournamentDocument { CompetitionId = league.Id,
                State = System.Text.Json.JsonSerializer.Serialize(new CupState { Options = input.Cup ?? new() }, TournamentEndpoints.Json) });
            db.Add(new RoleAssignment { UserId = id, CompetitionId = league.Id });
            db.Add(new CompetitionTiebreaker { CompetitionId = league.Id, Priority = 1, CriterionCode = "GOAL_DIFFERENCE" });
            db.Add(new CompetitionTiebreaker { CompetitionId = league.Id, Priority = 2, CriterionCode = "GOALS_FOR" });
            await db.SaveChangesAsync();
            return Results.Created($"/competitions/{league.Id}", new { league.Id });
        });
        group.MapGet("", async (ClaimsPrincipal p, LeagueDb db) => await Visible(db, UserId(p))
            .OrderBy(x => x.Name).ThenBy(x => x.Id).Select(x => new
            {
                x.Id,
                x.Name,
                x.StartsOn,
                x.FormatCode,
                x.EndsOn,
                canCreate = db.Users.Any(u => u.Id == UserId(p) && u.CanCreateCompetitions)
            }).ToListAsync());
        group.MapGet("/{id:guid}", async (Guid id, ClaimsPrincipal p, LeagueDb db) =>
        {
            var league = await Visible(db, UserId(p)).Where(x => x.Id == id)
                .Select(x => new
                {
                    x.Id,
                    x.Name,
                    x.FormatCode,
                    x.Status,
                    x.PublishedAt,
                    x.StartsOn,
                    x.EndsOn,
                    x.Timezone,
                    x.Rules,
                    canRegister = db.RoleAssignments.Any(r => r.CompetitionId == id && r.UserId == UserId(p) && r.RoleCode == "TEAM_MANAGER"),
                    canReview = db.RoleAssignments.Any(r => r.CompetitionId == id && r.UserId == UserId(p) && r.RoleCode == "ORGANIZER")
                }).SingleOrDefaultAsync();
            return league == null ? Results.NotFound() : Results.Ok(league);
        });
    }

    private static Guid UserId(ClaimsPrincipal p) => Guid.Parse(p.FindFirstValue("sub")!);

    private static IQueryable<Competition> Visible(LeagueDb db, Guid userId) => db.Competitions.Where(c =>
        db.Users.Any(u => u.Id == userId && u.Status == "ACTIVE") &&
        db.RoleAssignments.Any(r => r.UserId == userId && r.CompetitionId == c.Id && (r.RoleCode == "ORGANIZER" || r.RoleCode == "TEAM_MANAGER")));
}
