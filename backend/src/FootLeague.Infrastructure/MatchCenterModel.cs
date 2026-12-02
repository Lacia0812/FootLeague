using FootLeague.Domain;
using Microsoft.EntityFrameworkCore;

namespace FootLeague.Infrastructure;
internal static class MatchCenterModel
{
    internal static void Configure(ModelBuilder model)
    {
        var assignment = model.Entity<RefereeAssignment>();
        assignment.ToTable("referee_assignments"); assignment.HasKey(x => x.FixtureId);
        assignment.HasOne<Fixture>().WithOne().HasForeignKey<RefereeAssignment>(x => new { x.FixtureId, x.CompetitionId }).HasPrincipalKey<Fixture>(x => new { x.Id, x.CompetitionId });
        assignment.HasOne<User>().WithMany().HasForeignKey(x => x.RefereeId).OnDelete(DeleteBehavior.Restrict);
        assignment.HasOne<User>().WithMany().HasForeignKey(x => x.AssignedBy).OnDelete(DeleteBehavior.Restrict);
        var report = model.Entity<MatchReport>();
        report.ToTable("match_reports", t => { t.HasCheckConstraint("valid_match_report_status", "status IN ('DRAFT','PENDING','CONFIRMED')"); t.HasCheckConstraint("valid_match_report_score", "home_score >= 0 AND away_score >= 0 AND version >= 0"); });
        report.HasKey(x => x.FixtureId); report.Property(x => x.Document).HasColumnType("jsonb");
        report.HasOne<RefereeAssignment>().WithOne().HasForeignKey<MatchReport>(x => x.FixtureId);
        foreach (var field in new[] { "EditedBy", "SubmittedBy", "ConfirmedBy", "ReturnedBy" })
            report.HasOne<User>().WithMany().HasForeignKey(field).OnDelete(DeleteBehavior.Restrict);
        var action = model.Entity<MatchReportAction>();
        action.ToTable("match_report_actions"); action.HasKey(x => x.Id);
        action.Property(x => x.Snapshot).HasColumnType("jsonb");
        action.HasOne<MatchReport>().WithMany().HasForeignKey(x => x.FixtureId);
        action.HasOne<User>().WithMany().HasForeignKey(x => x.ActorId).OnDelete(DeleteBehavior.Restrict);
        var stat = model.Entity<MatchPlayerStatistic>();
        stat.ToTable("match_player_statistics", t => t.HasCheckConstraint("valid_match_player_statistics", "goals >= 0 AND own_goals >= 0 AND assists >= 0 AND yellow_cards >= 0 AND red_cards >= 0"));
        stat.HasKey(x => new { x.FixtureId, x.PlayerId });
        stat.HasOne<Fixture>().WithMany().HasForeignKey(x => new { x.FixtureId, x.CompetitionId }).HasPrincipalKey(x => new { x.Id, x.CompetitionId });
        stat.HasOne<CompetitionTeamPlayer>().WithMany().HasForeignKey(x => x.PlayerId).OnDelete(DeleteBehavior.Restrict);
        stat.HasOne<CompetitionTeam>().WithMany().HasForeignKey(x => new { x.TeamId, x.CompetitionId }).HasPrincipalKey(x => new { x.Id, x.CompetitionId }).OnDelete(DeleteBehavior.Restrict);
    }
}
