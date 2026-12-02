using System.Text.Json;
using FootLeague.Domain;
using Microsoft.EntityFrameworkCore;

namespace FootLeague.Infrastructure;

public sealed class LeagueDb(DbContextOptions<LeagueDb> options) : DbContext(options)
{
    public DbSet<User> Users => Set<User>();
    public DbSet<Competition> Competitions => Set<Competition>();
    public DbSet<RoleAssignment> RoleAssignments => Set<RoleAssignment>();

    protected override void OnModelCreating(ModelBuilder model)
    {
        MatchCenterModel.Configure(model);
        var user = model.Entity<User>();
        user.ToTable("users");
        user.Property(x => x.Email).HasMaxLength(254);
        user.HasIndex(x => x.Email).IsUnique();
        var league = model.Entity<Competition>();
        league.ToTable("competitions", t => t.HasCheckConstraint("valid_dates", "ends_on >= starts_on"));
        league.Property(x => x.Name).HasMaxLength(200);
        league.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedBy).OnDelete(DeleteBehavior.Restrict);
        var rules = model.Entity<CompetitionRules>();
        rules.ToTable("competition_rules", t => t.HasCheckConstraint("valid_minutes", "match_duration_minutes > 0 AND slot_buffer_minutes >= 0 AND minimum_rest_minutes >= 0"));
        rules.HasKey(x => x.CompetitionId);
        league.HasOne(x => x.Rules).WithOne().HasForeignKey<CompetitionRules>(x => x.CompetitionId);
        var tie = model.Entity<CompetitionTiebreaker>();
        tie.ToTable("competition_tiebreakers");
        tie.HasOne<Competition>().WithMany().HasForeignKey(x => x.CompetitionId);
        tie.HasIndex(x => new { x.CompetitionId, x.Priority }).IsUnique();
        tie.HasIndex(x => new { x.CompetitionId, x.CriterionCode }).IsUnique();
        var role = model.Entity<RoleAssignment>();
        role.ToTable("role_assignments");
        role.HasOne<User>().WithMany().HasForeignKey(x => x.UserId);
        role.HasOne<Competition>().WithMany().HasForeignKey(x => x.CompetitionId);
        role.HasIndex(x => new { x.UserId, x.CompetitionId, x.RoleCode }).IsUnique();
        RegistrationModel.Configure(model);
        ScheduleModel.Configure(model);
        var tournament = model.Entity<TournamentDocument>();
        tournament.ToTable("tournament_documents");
        tournament.HasKey(x => x.CompetitionId);
        tournament.Property(x => x.State).HasColumnType("jsonb");
        tournament.HasOne<Competition>().WithOne().HasForeignKey<TournamentDocument>(x => x.CompetitionId);
        foreach (var entity in model.Model.GetEntityTypes())
        {
            foreach (var property in entity.GetProperties())
                property.SetColumnName(JsonNamingPolicy.SnakeCaseLower.ConvertName(property.Name));
        }
    }
}
