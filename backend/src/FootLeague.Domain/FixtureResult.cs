namespace FootLeague.Domain;

// Absence of a row means not entered; zero goals is a real score.
public sealed class FixtureResult
{
    public Guid FixtureId { get; set; }
    public Guid CompetitionId { get; set; }
    public int HomeScore { get; set; }
    public int AwayScore { get; set; }
    public Guid UpdatedBy { get; set; }
    public DateTimeOffset UpdatedAt { get; set; }
}
