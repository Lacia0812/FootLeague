namespace FootLeague.Domain;

// One transactionally replaced document per tournament. Fixture/node IDs are stable inside it.
public sealed class TournamentDocument
{
    public Guid CompetitionId { get; set; }
    public string State { get; set; } = "{}";
}
