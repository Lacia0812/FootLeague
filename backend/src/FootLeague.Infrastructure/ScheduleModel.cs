using FootLeague.Domain;
using Microsoft.EntityFrameworkCore;

namespace FootLeague.Infrastructure;

internal static class ScheduleModel
{
    internal static void Configure(ModelBuilder model)
    {
        var schedule = model.Entity<FixtureSchedule>();
        schedule.ToTable("fixture_schedules", t => t.HasCheckConstraint("valid_schedule_team_count", "team_count >= 2"));
        schedule.HasKey(x => x.CompetitionId);
        schedule.HasOne<Competition>().WithOne().HasForeignKey<FixtureSchedule>(x => x.CompetitionId);
        schedule.HasOne<User>().WithMany().HasForeignKey(x => x.CreatedBy).OnDelete(DeleteBehavior.Restrict);
        var round = model.Entity<FixtureRound>();
        round.ToTable("fixture_rounds", t => t.HasCheckConstraint("valid_fixture_round", "number > 0 AND leg IN (1,2)"));
        round.HasKey(x => new { x.CompetitionId, x.Number });
        round.HasOne<FixtureSchedule>().WithMany().HasForeignKey(x => x.CompetitionId);
        round.HasOne<CompetitionTeam>().WithMany().HasForeignKey(x => new { x.ByeTeamId, x.CompetitionId })
            .HasPrincipalKey(x => new { x.Id, x.CompetitionId }).OnDelete(DeleteBehavior.Restrict);
        var fixture = model.Entity<Fixture>();
        fixture.ToTable("fixtures", t => t.HasCheckConstraint("different_fixture_teams", "home_team_id <> away_team_id"));
        fixture.HasIndex(x => new { x.CompetitionId, x.HomeTeamId, x.AwayTeamId }).IsUnique();
        fixture.HasOne<FixtureRound>().WithMany().HasForeignKey(x => new { x.CompetitionId, x.RoundNumber });
        fixture.HasOne<CompetitionTeam>().WithMany().HasForeignKey(x => new { x.HomeTeamId, x.CompetitionId })
            .HasPrincipalKey(x => new { x.Id, x.CompetitionId }).OnDelete(DeleteBehavior.Restrict);
        fixture.HasOne<CompetitionTeam>().WithMany().HasForeignKey(x => new { x.AwayTeamId, x.CompetitionId })
            .HasPrincipalKey(x => new { x.Id, x.CompetitionId }).OnDelete(DeleteBehavior.Restrict);
        var assignment = model.Entity<ScheduleAssignment>();
        assignment.ToTable("schedule_assignments");
        assignment.HasKey(x => x.FixtureId);
        assignment.Property(x => x.VenueName).HasMaxLength(150);
        assignment.Property(x => x.VenueKey).HasMaxLength(150);
        assignment.HasOne<Fixture>().WithOne().HasForeignKey<ScheduleAssignment>(x => new { x.FixtureId, x.CompetitionId })
            .HasPrincipalKey<Fixture>(x => new { x.Id, x.CompetitionId });
        assignment.HasIndex(x => new { x.CompetitionId, x.StartsAt, x.VenueKey }).IsUnique();
        var result = model.Entity<FixtureResult>();
        result.ToTable("fixture_results", t => t.HasCheckConstraint("nonnegative_fixture_scores", "home_score >= 0 AND away_score >= 0"));
        result.HasKey(x => x.FixtureId);
        result.HasOne<Fixture>().WithOne().HasForeignKey<FixtureResult>(x => new { x.FixtureId, x.CompetitionId })
            .HasPrincipalKey<Fixture>(x => new { x.Id, x.CompetitionId });
        result.HasOne<User>().WithMany().HasForeignKey(x => x.UpdatedBy).OnDelete(DeleteBehavior.Restrict);
    }
}
