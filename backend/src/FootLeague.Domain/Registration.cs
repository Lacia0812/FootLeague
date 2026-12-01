namespace FootLeague.Domain;

public sealed class Team
{
    public Guid Id { get; set; }
    public required string Name { get; set; }
    public Guid CreatedBy { get; set; }
}

public sealed class CompetitionTeam
{
    public Guid Id { get; set; }
    public Guid CompetitionId { get; set; }
    public Guid TeamId { get; set; }
    public Team Team { get; set; } = null!;
    public string RegistrationStatus { get; set; } = "DRAFT";
    public DateTimeOffset? SubmittedAt { get; set; }
    public DateTimeOffset? DecidedAt { get; set; }
    public Guid? DecidedBy { get; set; }
    public string? RejectionReason { get; set; }
    public List<CompetitionTeamPlayer> Players { get; set; } = [];
}

public sealed class Player
{
    public Guid Id { get; set; }
    public required string IdentityCode { get; set; }
}

public sealed class CompetitionTeamPlayer
{
    public Guid Id { get; set; }
    public Guid CompetitionId { get; set; }
    public Guid CompetitionTeamId { get; set; }
    public Guid PlayerId { get; set; }
    public Player Player { get; set; } = null!;
    // Name on this roster stays unchanged if another league uses the same code.
    public required string FullName { get; set; }
}
