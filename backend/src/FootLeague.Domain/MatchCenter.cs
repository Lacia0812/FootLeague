namespace FootLeague.Domain;

public sealed class RefereeAssignment
{
    public Guid FixtureId { get; set; }
    public Guid CompetitionId { get; set; }
    public Guid RefereeId { get; set; }
    public Guid AssignedBy { get; set; }
    public DateTimeOffset AssignedAt { get; set; }
}
public sealed class MatchReport
{
    public Guid FixtureId { get; set; }
    public string Status { get; set; } = "DRAFT";
    public int Version { get; set; }
    public string Document { get; set; } = "{}";
    public int HomeScore { get; set; }
    public int AwayScore { get; set; }
    public Guid? EditedBy { get; set; }
    public DateTimeOffset? EditedAt { get; set; }
    public Guid? SubmittedBy { get; set; }
    public DateTimeOffset? SubmittedAt { get; set; }
    public Guid? ConfirmedBy { get; set; }
    public DateTimeOffset? ConfirmedAt { get; set; }
    public Guid? ReturnedBy { get; set; }
    public DateTimeOffset? ReturnedAt { get; set; }
    public string? ReturnReason { get; set; }
}
public sealed class MatchReportAction
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid FixtureId { get; set; }
    public required string Kind { get; set; }
    public Guid ActorId { get; set; }
    public DateTimeOffset At { get; set; }
    public string? Reason { get; set; }
    public string Snapshot { get; set; } = "{}";
}
public sealed class MatchPlayerStatistic
{
    public Guid FixtureId { get; set; }
    public Guid PlayerId { get; set; } // competition_team_players.id, not a name/identity string
    public Guid CompetitionId { get; set; }
    public Guid TeamId { get; set; }
    public int Goals { get; set; }
    public int OwnGoals { get; set; }
    public int Assists { get; set; }
    public int YellowCards { get; set; }
    public int RedCards { get; set; }
}
