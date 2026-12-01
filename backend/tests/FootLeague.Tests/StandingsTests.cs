using FootLeague.Application;

namespace FootLeague.Tests;

public class StandingsTests
{
    [Fact]
    public void LatestScoresUseConfiguredPointsAndCompetitionRanking()
    {
        var teams = Enumerable.Range(0, 4).Select(i => new StandingTeam(Guid.NewGuid(), $"Team {i}")).ToArray();
        StandingScore Score(int h, int a, int hs, int aws) => new(teams[h].Id, teams[a].Id, hs, aws);
        var criteria = new[] { new StandingCriterion("GOAL_DIFFERENCE", "DESC"), new StandingCriterion("GOALS_FOR", "DESC") };
        var empty = Standings.Calculate(teams, [], 5, 2, 0, criteria);
        Assert.All(empty, r => { Assert.Equal(0, r.Played); Assert.Equal(1, r.Rank); });
        var draw = Standings.Calculate(teams, [Score(0, 1, 0, 0)], 5, 2, 0, criteria);
        Assert.Equal(2, draw.Single(r => r.TeamId == teams[0].Id).Points);
        Assert.Equal(1, draw.Single(r => r.TeamId == teams[1].Id).Drawn);
        var edited = Standings.Calculate(teams, [Score(0, 1, 2, 1)], 5, 2, 0, criteria);
        Assert.Equal(5, edited[0].Points);
        Assert.Equal(1, edited[0].Played);
        Assert.Equal(1, edited[0].GoalDifference);
        Assert.Equal(-1, edited.Single(r => r.TeamId == teams[1].Id).GoalDifference);
        Assert.Equal(new[] { 1, 2, 2, 4 }, edited.Select(r => r.Rank));
        var tied = Standings.Calculate(teams, [Score(0, 1, 2, 1), Score(2, 3, 3, 2)], 3, 1, 0, criteria);
        Assert.Equal(teams[2].Id, tied[0].TeamId); // Same points/GD, goals scored decides.
        var reversed = Standings.Calculate(teams, [Score(0, 1, 2, 1), Score(2, 3, 3, 2)], 3, 1, 0, criteria.Reverse().ToArray());
        Assert.Equal(teams[2].Id, reversed[0].TeamId);
    }
}
