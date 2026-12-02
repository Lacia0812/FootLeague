using FootLeague.Application;

namespace FootLeague.Tests;
public class MatchReportTests
{
    [Fact]
    public void OwnGoalCreditsOpponentWithoutCreditingIndividualAndCountsOtherEvents()
    {
        var h = Guid.NewGuid(); var a = Guid.NewGuid(); var p = Guid.NewGuid(); var q = Guid.NewGuid(); var b = Guid.NewGuid();
        var roster = new[] { new ReportPlayer(p,h), new ReportPlayer(q,h), new ReportPlayer(b,a) };
        var goal = new ReportEvent { Id = Guid.NewGuid(), Type = "GOAL", Minute = 10, PlayerId = p };
        var d = new ReportDocument { HomeLineup = [p,q], AwayLineup = [b], Events = [goal,
            new() { Id = Guid.NewGuid(), Type = "ASSIST", Minute = 10, PlayerId = q, GoalEventId = goal.Id },
            new() { Id = Guid.NewGuid(), Type = "OWN_GOAL", Minute = 20, PlayerId = b },
            new() { Id = Guid.NewGuid(), Type = "GOAL", Minute = 30, PlayerId = b },
            new() { Id = Guid.NewGuid(), Type = "YELLOW", Minute = 35, PlayerId = b },
            new() { Id = Guid.NewGuid(), Type = "RED", Minute = 40, PlayerId = b },
            new() { Id = Guid.NewGuid(), Type = "SUBSTITUTION", Minute = 45, PlayerId = p, RelatedPlayerId = q }] };
        var result = MatchReportRules.Evaluate(d,h,a,roster,true);
        Assert.Equal(2,result.Home); Assert.Equal(1,result.Away);
        Assert.Equal(1,result.Players.Single(x => x.PlayerId == b).Goals);
        Assert.Equal(1,result.Players.Single(x => x.PlayerId == b).OwnGoals);
        Assert.Equal(1,result.Players.Single(x => x.PlayerId == q).Assists);
        Assert.Equal(1,result.Players.Single(x => x.PlayerId == b).YellowCards);
        Assert.Equal(1,result.Players.Single(x => x.PlayerId == b).RedCards);
    }
    [Fact]
    public void DraftMayBeEmptyButSubmissionAndUnknownPlayersAreRejected()
    {
        var h = Guid.NewGuid(); var a = Guid.NewGuid(); var d = new ReportDocument();
        Assert.Equal(0,MatchReportRules.Evaluate(d,h,a,[],false).Home);
        Assert.Throws<ArgumentException>(() => MatchReportRules.Evaluate(d,h,a,[],true));
        d.HomeLineup.Add(Guid.NewGuid());
        Assert.Throws<ArgumentException>(() => MatchReportRules.Evaluate(d,h,a,[],false));
    }
    [Fact]
    public void DuplicateEventsAndAssistOnOwnGoalAreRejected()
    {
        var h = Guid.NewGuid(); var a = Guid.NewGuid(); var p = Guid.NewGuid(); var b = Guid.NewGuid();
        var roster = new[] {new ReportPlayer(p,h),new ReportPlayer(b,a)};
        var own = new ReportEvent {Id = Guid.NewGuid(),Type = "OWN_GOAL",Minute = 1,PlayerId = b};
        var d = new ReportDocument {HomeLineup=[p],AwayLineup=[b],Events=[own,own]};
        Assert.Throws<ArgumentException>(() => MatchReportRules.Evaluate(d,h,a,roster,true));
        d.Events = [own,new() {Id=Guid.NewGuid(),Type="ASSIST",Minute=1,PlayerId=p,GoalEventId=own.Id}];
        Assert.Throws<ArgumentException>(() => MatchReportRules.Evaluate(d,h,a,roster,true));
    }
}
