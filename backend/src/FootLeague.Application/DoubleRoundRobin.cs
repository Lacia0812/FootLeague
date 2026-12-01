namespace FootLeague.Application;

public sealed record Pairing(Guid HomeTeamId, Guid AwayTeamId);
public sealed record RoundPairings(int Number, int Leg, Guid? ByeTeamId, List<Pairing> Matches);

public static class DoubleRoundRobin
{
    public static List<RoundPairings> Generate(IReadOnlyList<Guid> teams)
    {
        if (teams.Count < 2 || teams.Distinct().Count() != teams.Count || teams.Contains(Guid.Empty))
            throw new ArgumentException("At least two distinct teams are required.", nameof(teams));
        var rotation = teams.Select(id => (Guid?)id).ToList();
        if (rotation.Count % 2 != 0) rotation.Add(null);
        var rounds = new List<RoundPairings>();
        var perLeg = rotation.Count - 1;
        for (var r = 0; r < perLeg; r++)
        {
            var matches = new List<Pairing>();
            Guid? bye = null;
            for (var i = 0; i < rotation.Count / 2; i++)
            {
                var a = rotation[i];
                var b = rotation[rotation.Count - 1 - i];
                if (a == null || b == null) bye = a ?? b;
                else matches.Add(r % 2 == 0 ? new(a.Value, b.Value) : new(b.Value, a.Value));
            }
            rounds.Add(new(r + 1, 1, bye, matches));
            var last = rotation[^1];
            rotation.RemoveAt(rotation.Count - 1);
            rotation.Insert(1, last);
        }
        rounds.AddRange(rounds.ToArray().Select(r => new RoundPairings(r.Number + perLeg, 2, r.ByeTeamId,
            r.Matches.Select(m => new Pairing(m.AwayTeamId, m.HomeTeamId)).ToList())));
        return rounds;
    }
}
