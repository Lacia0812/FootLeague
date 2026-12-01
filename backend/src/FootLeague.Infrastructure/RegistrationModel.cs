using FootLeague.Domain;
using Microsoft.EntityFrameworkCore;

namespace FootLeague.Infrastructure;

internal static class RegistrationModel
{
    internal static void Configure(ModelBuilder model)
    {
        var team = model.Entity<Team>();
        team.ToTable("teams");
        team.Property(t => t.Name).HasMaxLength(150);
        team.HasOne<User>().WithMany().HasForeignKey(t => t.CreatedBy).OnDelete(DeleteBehavior.Restrict);
        var entry = model.Entity<CompetitionTeam>();
        entry.ToTable("competition_teams", t => t.HasCheckConstraint("valid_registration_status", "registration_status IN ('DRAFT','PENDING','APPROVED','REJECTED')"));
        entry.HasIndex(e => new { e.CompetitionId, e.TeamId }).IsUnique();
        entry.HasOne<Competition>().WithMany().HasForeignKey(e => e.CompetitionId);
        entry.HasOne<User>().WithMany().HasForeignKey(e => e.DecidedBy).OnDelete(DeleteBehavior.Restrict);
        var player = model.Entity<Player>();
        player.ToTable("players");
        player.Property(p => p.IdentityCode).HasMaxLength(50);
        player.HasIndex(p => p.IdentityCode).IsUnique();
        var member = model.Entity<CompetitionTeamPlayer>();
        member.ToTable("competition_team_players");
        member.Property(p => p.FullName).HasMaxLength(150);
        member.HasIndex(p => new { p.CompetitionId, p.PlayerId }).IsUnique().HasDatabaseName("uq_league_player");
        entry.HasMany(e => e.Players).WithOne().HasForeignKey(p => new { p.CompetitionTeamId, p.CompetitionId }).HasPrincipalKey(e => new { e.Id, e.CompetitionId });
    }
}
