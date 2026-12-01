namespace FootLeague.Application;

public sealed record StandingTeam(Guid Id, string Name);
public sealed record StandingScore(Guid HomeTeamId, Guid AwayTeamId, int HomeScore, int AwayScore);
public sealed record StandingCriterion(string Code, string Direction);
public sealed class StandingRow(Guid teamId, string teamName)
{
    public int Rank { get; set; }
    public Guid TeamId { get; } = teamId;
    public string TeamName { get; } = teamName;
    public int Played => Won + Drawn + Lost;
    public int Won { get; set; }
    public int Drawn { get; set; }
    public int Lost { get; set; }
    public long GoalsFor { get; set; }
    public long GoalsAgainst { get; set; }
    public long GoalDifference => GoalsFor - GoalsAgainst;
    public long Points { get; set; }
}

public static class Standings
{
    public static IReadOnlyList<StandingRow> Calculate(IEnumerable<StandingTeam> teams, IEnumerable<StandingScore> scores,
        int win, int draw, int loss, IReadOnlyList<StandingCriterion> criteria)
    {
        var rows = teams.ToDictionary(t => t.Id, t => new StandingRow(t.Id, t.Name));
        foreach (var s in scores)
        {
            var h = rows[s.HomeTeamId];
            var a = rows[s.AwayTeamId];
            h.GoalsFor += s.HomeScore; h.GoalsAgainst += s.AwayScore;
            a.GoalsFor += s.AwayScore; a.GoalsAgainst += s.HomeScore;
            if (s.HomeScore == s.AwayScore) { h.Drawn++; a.Drawn++; h.Points += draw; a.Points += draw; }
            else
            {
                var winner = s.HomeScore > s.AwayScore ? h : a;
                var loser = s.HomeScore > s.AwayScore ? a : h;
                winner.Won++; winner.Points += win;
                loser.Lost++; loser.Points += loss;
            }
        }
        long Value(StandingRow r, string code) => code switch
        {
            "GOAL_DIFFERENCE" => r.GoalDifference,
            "GOALS_FOR" => r.GoalsFor,
            _ => throw new InvalidOperationException($"Unsupported standings criterion: {code}")
        };
        int Compare(StandingRow a, StandingRow b)
        {
            var result = b.Points.CompareTo(a.Points);
            foreach (var c in criteria)
            {
                if (result != 0) break;
                result = c.Direction == "ASC" ? Value(a, c.Code).CompareTo(Value(b, c.Code)) : Value(b, c.Code).CompareTo(Value(a, c.Code));
            }
            return result;
        }
        var ordered = rows.Values.OrderBy(r => r, Comparer<StandingRow>.Create(Compare)).ThenBy(r => r.TeamId).ToList();
        for (var i = 0; i < ordered.Count; i++)
            ordered[i].Rank = i > 0 && Compare(ordered[i - 1], ordered[i]) == 0 ? ordered[i - 1].Rank : i + 1;
        return ordered;
    }
}
