namespace FootLeague.Domain;

public sealed class FixtureSchedule
{
    public Guid CompetitionId { get; set; }
    public Guid CreatedBy { get; set; }
    public DateTimeOffset CreatedAt { get; set; }
    public int TeamCount { get; set; }
}

public sealed class FixtureRound
{
    public Guid CompetitionId { get; set; }
    public int Number { get; set; }
    public int Leg { get; set; }
    public Guid? ByeTeamId { get; set; }
}

// A fixture keeps its identity when venue/time assignments are added later.
public sealed class Fixture
{
    public Guid Id { get; set; }
    public Guid CompetitionId { get; set; }
    public int RoundNumber { get; set; }
    public Guid HomeTeamId { get; set; }
    public Guid AwayTeamId { get; set; }
}

public sealed class ScheduleAssignment
{
    public Guid FixtureId { get; set; }
    public Guid CompetitionId { get; set; }
    public required string VenueName { get; set; }
    public required string VenueKey { get; set; }
    public DateTimeOffset StartsAt { get; set; }
}
