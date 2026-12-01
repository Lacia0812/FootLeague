using FootLeague.Application;

namespace FootLeague.Tests;

public class DoubleRoundRobinTests
{
    [Theory]
    [InlineData(2)]
    [InlineData(4)]
    [InlineData(5)]
    [InlineData(6)]
    [InlineData(3)]
    public void EveryPairPlaysBothDirectionsAndNoTeamPlaysTwiceInRound(int n)
    {
        var teams = Enumerable.Range(0, n).Select(_ => Guid.NewGuid()).ToArray();
        var rounds = DoubleRoundRobin.Generate(teams);
        Assert.Equal(2 * (n % 2 == 0 ? n - 1 : n), rounds.Count);
        var matches = rounds.SelectMany(r => r.Matches).ToArray();
        Assert.Equal(n * (n - 1), matches.Length);
        foreach (var a in teams)
            foreach (var b in teams.Where(b => b != a))
                Assert.Single(matches, m => m.HomeTeamId == a && m.AwayTeamId == b);
        foreach (var r in rounds)
        {
            var playing = r.Matches.SelectMany(m => new[] { m.HomeTeamId, m.AwayTeamId }).ToArray();
            Assert.Equal(n / 2, r.Matches.Count);
            Assert.Equal(playing.Length, playing.Distinct().Count());
            if (n % 2 == 0) Assert.Null(r.ByeTeamId);
            else Assert.Equal(teams.Except(playing).Single(), r.ByeTeamId);
        }
        foreach (var t in teams)
            foreach (var leg in new[] { 1, 2 })
                Assert.Equal(n % 2, rounds.Count(r => r.Leg == leg && r.ByeTeamId == t));
    }
}
