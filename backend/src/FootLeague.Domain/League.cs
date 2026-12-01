namespace FootLeague.Domain;

public sealed class User
{
    public Guid Id { get; set; }
    public required string Email { get; set; }
    public required string DisplayName { get; set; }
    public required string PasswordHash { get; set; }
    public string Status { get; set; } = "ACTIVE";
    public bool CanCreateCompetitions { get; set; }
}

public sealed class Competition
{
    public Guid Id { get; set; }
    public required string Name { get; set; }
    public string FormatCode { get; set; } = "DOUBLE_ROUND_ROBIN";
    public string Status { get; set; } = "DRAFT";
    public DateTimeOffset? PublishedAt { get; set; }
    public string Timezone { get; set; } = "Asia/Ho_Chi_Minh";
    public DateOnly StartsOn { get; set; }
    public DateOnly EndsOn { get; set; }
    public Guid CreatedBy { get; set; }
    public int Version { get; set; } = 1;
    public CompetitionRules Rules { get; set; } = new();
}

public sealed class CompetitionRules
{
    public Guid CompetitionId { get; set; }
    public short PointsForWin { get; set; } = 3;
    public short PointsForDraw { get; set; } = 1;
    public short PointsForLoss { get; set; }
    public short MinPlayersPerTeam { get; set; } = 11;
    public short MaxPlayersPerTeam { get; set; } = 25;
    public short MatchDurationMinutes { get; set; }
    public short SlotBufferMinutes { get; set; }
    public int MinimumRestMinutes { get; set; }
}

public sealed class CompetitionTiebreaker
{
    public Guid Id { get; set; }
    public Guid CompetitionId { get; set; }
    public short Priority { get; set; }
    public required string CriterionCode { get; set; }
    public string Direction { get; set; } = "DESC";
}

public sealed class RoleAssignment
{
    public Guid Id { get; set; }
    public Guid UserId { get; set; }
    public Guid CompetitionId { get; set; }
    public string RoleCode { get; set; } = "ORGANIZER";
}
