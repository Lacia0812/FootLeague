using FootLeague.Application;
using System.Text.Json;

namespace FootLeague.Tests;

public class TournamentTests
{
    [Fact]
    public void OfficialTableUsesReverseDecisionAndSameQualifiers()
    {
        var ids = Teams(4); var teams = ids.Select((id, i) => new StandingTeam(id, $"T{i}")).ToList();
        var state = TournamentEngine.Create(ids, new() { QualifyPerGroup = 1 }, true);
        foreach (var match in state.Groups.SelectMany(g => g.Matches)) TournamentEngine.Enter(state, match.Id, Score(0, 0));
        foreach (var group in state.Groups)
        {
            var raw = TournamentEngine.RawTable(group, teams, 3, 1, 0, []);
            Assert.All(raw, row => Assert.Equal(1, row.Rank));
            var reversed = raw.Select(r => r.TeamId).Reverse().ToList();
            TournamentEngine.Decide(group, reversed, "Reverse default order", ids[0], raw);
            var official = TournamentEngine.Table(group, teams, 3, 1, 0, []);
            Assert.Equal(reversed, official.Select(r => r.TeamId));
            Assert.Equal(new[] { 1, 2 }, official.Select(r => r.Rank));
        }
        TournamentEngine.Qualify(state, teams, 3, 1, 0, []);
        Assert.Equal(state.Groups[0].Decision![0], state.Nodes[0].Home);
        Assert.Equal(state.Groups[1].Decision![0], state.Nodes[0].Away);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void FirstLegCorrectionClearsOldDecidersOrRollsBackEntireState(bool finalPlayed)
    {
        var s = TournamentEngine.Create(Teams(4), new() { Legs = 2, ExtraTime = true }, false);
        var semi = s.Nodes[0]; var first = semi.Matches[0]; var second = semi.Matches[1];
        TournamentEngine.Enter(s, first.Id, Score(1, 0));
        TournamentEngine.Enter(s, second.Id, new() { Home = 1, Away = 0, ExtraHome = 0, ExtraAway = 0, PenaltyHome = 5, PenaltyAway = 4 });
        var other = s.Nodes[1];
        TournamentEngine.Enter(s, other.Matches[0].Id, Score(2, 0));
        TournamentEngine.Enter(s, other.Matches[1].Id, Score(0, 1));
        if (finalPlayed) TournamentEngine.Enter(s, s.Nodes.Last().Matches[0].Id, Score(1, 0));
        var before = JsonSerializer.Serialize(s);
        if (finalPlayed)
        {
            Assert.Throws<ArgumentException>(() => TournamentEngine.Enter(s, first.Id, Score(2, 0)));
            Assert.Equal(before, JsonSerializer.Serialize(s));
        }
        else
        {
            TournamentEngine.Enter(s, first.Id, Score(2, 0));
            Assert.Equal(first.Home, semi.Winner);
            Assert.Null(second.Score!.PenaltyHome); Assert.Null(second.Score.ExtraHome);
            var total = TournamentEngine.Aggregate(semi)!;
            Assert.Equal(2, total.Home); Assert.Equal(1, total.Away);
            Assert.Equal(first.Home, s.Nodes.Last().Home);
        }
    }
    private static List<Guid> Teams(int count) => Enumerable.Range(0, count).Select(_ => Guid.NewGuid()).ToList();
    private static CupScore Score(int h, int a, int? ph = null, int? pa = null) => new() { Home = h, Away = a, PenaltyHome = ph, PenaltyAway = pa };
    private static void Finish(CupState s)
    {
        while (s.Champion == null)
        {
            var match = s.Nodes.SelectMany(n => n.Matches).First(m => m.Score == null && m.Home != Guid.Empty && m.Away != Guid.Empty);
            TournamentEngine.Enter(s, match.Id, match.Leg == 2 ? Score(0, 2) : Score(2, 0));
        }
    }
    [Fact]
    public void FiveSeedsByesHaveFourRealMatchesAndChampion()
    {
        var teams = Teams(5); var s = TournamentEngine.Create(teams, new(), false);
        Assert.Equal(3, s.Nodes.Count(n => n.Resolved && n.Matches.Count == 0));
        Finish(s);
        Assert.Equal(4, s.Nodes.Sum(n => n.Matches.Count));
        Assert.Contains(s.Champion!.Value, teams);
    }
    [Fact]
    public void TwoLegAggregateReversesTeamsAndFinalSinglePenalties()
    {
        var s = TournamentEngine.Create(Teams(4), new() { Legs = 2, FinalSingle = true }, false);
        var semi = s.Nodes.First(); var first = semi.Matches[0]; var second = semi.Matches[1];
        Assert.Equal(first.Home, second.Away);
        TournamentEngine.Enter(s, first.Id, Score(1, 0)); Assert.Null(semi.Winner);
        TournamentEngine.Enter(s, second.Id, Score(1, 0, 4, 5));
        Assert.Equal(first.Home, semi.Winner); // Penalties belong to return-leg teams.
        Finish(s); Assert.Equal(5, s.Nodes.Sum(n => n.Matches.Count));
    }
    [Fact]
    public void ExtraTimeAndDownstreamCorrectionAreGuarded()
    {
        var s = TournamentEngine.Create(Teams(4), new() { ExtraTime = true }, false);
        var semi = s.Nodes[0]; var match = semi.Matches[0];
        Assert.Throws<ArgumentException>(() => TournamentEngine.Enter(s, match.Id, Score(0, 0, 4, 3)));
        TournamentEngine.Enter(s, match.Id, new() { Home = 0, Away = 0, ExtraHome = 0, ExtraAway = 0, PenaltyHome = 4, PenaltyAway = 3 });
        var other = s.Nodes[1].Matches[0]; TournamentEngine.Enter(s, other.Id, Score(1, 0));
        var final = s.Nodes.Last().Matches[0]; var id = final.Id;
        TournamentEngine.Enter(s, match.Id, Score(0, 1));
        Assert.Equal(id, final.Id); Assert.Equal(match.Away, final.Home);
        TournamentEngine.Enter(s, final.Id, Score(1, 0));
        // Caller serializes a detached document and discards it on conflict.
        var copy = JsonSerializer.Deserialize<CupState>(JsonSerializer.Serialize(s))!;
        Assert.Throws<ArgumentException>(() => TournamentEngine.Enter(copy, match.Id, Score(1, 0)));
        Assert.Equal(match.Away, s.Champion);
    }
    [Fact]
    public void TenTeamsGroupTiesNeedRecordedDecisionAndCrossPairing()
    {
        var ids = Teams(10); var teams = ids.Select((id, i) => new StandingTeam(id, $"T{i}")).ToList();
        var criteria = new[] { new StandingCriterion("GOAL_DIFFERENCE", "DESC"), new StandingCriterion("GOALS_FOR", "DESC") };
        var s = TournamentEngine.Create(ids, new(), true);
        Assert.Equal(20, s.Groups.Sum(g => g.Matches.Count));
        foreach (var m in s.Groups.SelectMany(g => g.Matches)) TournamentEngine.Enter(s, m.Id, Score(0, 0));
        Assert.Throws<ArgumentException>(() => TournamentEngine.Qualify(s, teams, 3, 1, 0, criteria));
        foreach (var g in s.Groups)
            TournamentEngine.Decide(g, g.Teams.ToList(), "Bốc thăm theo điều lệ", ids[0], TournamentEngine.Table(g, teams, 3, 1, 0, criteria));
        TournamentEngine.Qualify(s, teams, 3, 1, 0, criteria);
        Assert.Equal(s.Groups[0].Teams[0], s.Nodes[0].Home);
        Assert.Equal(s.Groups[1].Teams[1], s.Nodes[0].Away);
        var count = s.Nodes.Count;
        TournamentEngine.Qualify(s, teams, 3, 1, 0, criteria); Assert.Equal(count, s.Nodes.Count);
        var idsBefore = s.Nodes.SelectMany(n => n.Matches).Select(m => m.Id).ToList();
        TournamentEngine.SuspendQualification(s);
        Assert.True(s.QualificationPending);
        TournamentEngine.Qualify(s, teams, 3, 1, 0, criteria);
        Assert.False(s.QualificationPending);
        Assert.Equal(idsBefore, s.Nodes.SelectMany(n => n.Matches).Select(m => m.Id));
        Finish(s); Assert.Equal(3, s.Nodes.Sum(n => n.Matches.Count)); Assert.NotNull(s.Champion);
        Assert.Throws<ArgumentException>(() => TournamentEngine.SuspendQualification(s));
        Assert.All(s.Groups, g => Assert.Single(g.DecisionHistory));
    }
}
