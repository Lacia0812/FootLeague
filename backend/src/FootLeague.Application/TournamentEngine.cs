using System.Text.Json;

namespace FootLeague.Application;

public sealed class CupOptions
{
    public int Legs { get; set; } = 1;
    public bool FinalSingle { get; set; } = true;
    public bool ExtraTime { get; set; }
    public int GroupCount { get; set; } = 2;
    public int QualifyPerGroup { get; set; } = 2;
}
public sealed class CupScore
{
    public required int Home { get; set; }
    public required int Away { get; set; }
    public int? ExtraHome { get; set; }
    public int? ExtraAway { get; set; }
    public int? PenaltyHome { get; set; }
    public int? PenaltyAway { get; set; }
}
public sealed class CupMatch
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid Home { get; set; }
    public Guid Away { get; set; }
    public int Leg { get; set; }
    public int Round { get; set; }
    public CupScore? Score { get; set; }
}
public sealed class CupNode
{
    public int Round { get; set; }
    public int Position { get; set; }
    public string HomeSource { get; set; } = "";
    public string AwaySource { get; set; } = "";
    public Guid? Home { get; set; }
    public Guid? Away { get; set; }
    public Guid? Winner { get; set; }
    public bool Resolved { get; set; }
    public List<CupMatch> Matches { get; set; } = [];
}
public sealed class CupGroup
{
    public string Name { get; set; } = "";
    public List<Guid> Teams { get; set; } = [];
    public List<CupMatch> Matches { get; set; } = [];
    public List<Guid>? Decision { get; set; }
    public string? DecisionReason { get; set; }
    public Guid? DecidedBy { get; set; }
    public DateTimeOffset? DecidedAt { get; set; }
    public List<CupDecision> DecisionHistory { get; set; } = [];
}
public sealed record CupDecision(List<Guid> Order, string Reason, Guid Actor, DateTimeOffset At);
public sealed record CupAggregate(Guid HomeId, Guid AwayId, long Home, long Away, int Played, int Legs);
public sealed class CupState
{
    public CupOptions Options { get; set; } = new();
    public List<Guid> Seeds { get; set; } = [];
    public List<CupGroup> Groups { get; set; } = [];
    public List<CupNode> Nodes { get; set; } = [];
    public Guid? Champion { get; set; }
    public bool QualificationPending { get; set; }
}

public static class TournamentEngine
{
    public static CupState Create(List<Guid> seeds, CupOptions options, bool groups)
    {
        if (seeds.Count < 2 || seeds.Count > 128 || seeds.Distinct().Count() != seeds.Count || seeds.Contains(Guid.Empty))
            throw new ArgumentException("Cần từ 2 đến 128 đội khác nhau.");
        if (options.Legs is not (1 or 2)) throw new ArgumentException("Chọn một hoặc hai lượt.");
        var state = new CupState { Seeds = seeds, Options = options };
        if (groups)
        {
            state.QualificationPending = true;
            if (options.GroupCount < 2 || options.QualifyPerGroup < 1 || options.QualifyPerGroup > seeds.Count / options.GroupCount || options.GroupCount * options.QualifyPerGroup < 2)
                throw new ArgumentException("Số bảng/suất đi tiếp không hợp lệ.");
            for (var i = 0; i < options.GroupCount; i++)
            {
                // Snake distribution follows the seed order, balancing consecutive seed bands.
                var teams = seeds.Where((_, index) => (index / options.GroupCount % 2 == 0 ? index % options.GroupCount : options.GroupCount - 1 - index % options.GroupCount) == i).ToList();
                if (teams.Count < 2) throw new ArgumentException("Mỗi bảng cần ít nhất 2 đội.");
                state.Groups.Add(new CupGroup { Name = $"Bảng {i + 1}", Teams = teams,
                    Matches = DoubleRoundRobin.Generate(teams).Where(r => r.Leg == 1).SelectMany(r => r.Matches.Select(m => new CupMatch { Home = m.HomeTeamId, Away = m.AwayTeamId, Leg = 1, Round = r.Number })).ToList() });
            }
        }
        else BuildBracket(state, seeds.Select((id, i) => (id, $"Hạt giống {i + 1}")).ToList());
        return state;
    }

    public static List<StandingRow> RawTable(CupGroup group, IReadOnlyList<StandingTeam> teams, int win, int draw, int loss, IReadOnlyList<StandingCriterion> criteria) =>
        Standings.Calculate(teams.Where(t => group.Teams.Contains(t.Id)), group.Matches.Where(m => m.Score != null)
            .Select(m => new StandingScore(m.Home, m.Away, m.Score!.Home, m.Score.Away)), win, draw, loss, criteria).ToList();

    public static List<StandingRow> Table(CupGroup group, IReadOnlyList<StandingTeam> teams, int win, int draw, int loss, IReadOnlyList<StandingCriterion> criteria)
    {
        var rows = RawTable(group, teams, win, draw, loss, criteria);
        if (group.Decision == null) return rows;
        return group.Decision.Select((id, index) =>
        {
            var row = rows.Single(r => r.TeamId == id);
            row.Rank = index + 1;
            return row;
        }).ToList();
    }

    public static CupAggregate? Aggregate(CupNode node)
    {
        if (node.Matches.Count < 2 || node.Home == null || node.Away == null) return null;
        long home = 0, away = 0;
        foreach (var m in node.Matches.Where(m => m.Score != null))
        {
            var s = m.Score!;
            var h = (long)s.Home + (s.ExtraHome ?? 0); var a = (long)s.Away + (s.ExtraAway ?? 0);
            home += m.Home == node.Home ? h : a; away += m.Home == node.Home ? a : h;
        }
        return new(node.Home.Value, node.Away.Value, home, away, node.Matches.Count(m => m.Score != null), node.Matches.Count);
    }

    public static void Qualify(CupState s, IReadOnlyList<StandingTeam> teams, int win, int draw, int loss, IReadOnlyList<StandingCriterion> criteria)
    {
        if (s.Groups.Any(g => g.Matches.Any(m => m.Score == null))) throw new ArgumentException("Chưa hoàn tất trận vòng bảng.");
        var qualifiers = new List<(Guid id, string label)>();
        var ordered = new List<List<Guid>>();
        foreach (var g in s.Groups)
        {
            var rows = Table(g, teams, win, draw, loss, criteria);
            var cutoff = s.Options.QualifyPerGroup;
            var relevantTie = rows.Take(cutoff).Any(r => rows.Count(x => x.Rank == r.Rank) > 1);
            if (relevantTie && g.Decision == null) throw new ArgumentException($"{g.Name}: chờ BTC phân xử thứ hạng đi tiếp.");
            var order = rows.Select(r => r.TeamId).ToList();
            ordered.Add(order.Take(cutoff).ToList());
        }
        // Cross adjacent groups: 1st G1 vs 2nd G2, 1st G2 vs 2nd G1 (generalized by reverse rank).
        for (var pair = 0; pair < s.Groups.Count; pair += 2)
            for (var rank = 0; rank < s.Options.QualifyPerGroup; rank++)
            {
                qualifiers.Add((ordered[pair][rank], $"Hạng {rank + 1} {s.Groups[pair].Name}"));
                if (pair + 1 < s.Groups.Count)
                {
                    var reverse = s.Options.QualifyPerGroup - 1 - rank;
                    qualifiers.Add((ordered[pair + 1][reverse], $"Hạng {reverse + 1} {s.Groups[pair + 1].Name}"));
                }
            }
        if (s.Nodes.Count == 0) BuildBracket(s, qualifiers, preservePairs: true);
        else
        {
            var first = s.Nodes.Where(n => n.Round == 1).OrderBy(n => n.Position).ToList();
            var padded = qualifiers.Select(x => (Guid?)x.id).ToList();
            while (padded.Count < first.Count * 2) padded.Add(null);
            for (var i = 0; i < first.Count; i++) SetParticipants(first[i], padded[i * 2], padded[i * 2 + 1]);
            Reconcile(s);
        }
        s.QualificationPending = false;
    }

    public static void SuspendQualification(CupState s)
    {
        if (s.Nodes.Any(n => n.Matches.Any(m => m.Score != null)))
            throw new ArgumentException("Xung đột: nhánh phụ thuộc đã có kết quả; không thể đổi đội đi tiếp.");
        foreach (var n in s.Nodes.Where(n => n.Round == 1)) SetParticipants(n, null, null);
        Reconcile(s);
        s.QualificationPending = true;
    }

    public static void Decide(CupGroup g, List<Guid> order, string reason, Guid actor, List<StandingRow> rows)
    {
        if (string.IsNullOrWhiteSpace(reason) || order.Count != g.Teams.Count || !order.Order().SequenceEqual(g.Teams.Order()))
            throw new ArgumentException("Phân xử cần đủ đội đúng bảng, không trùng và có lý do.");
        // Organizer can reorder only teams tied on every configured criterion.
        for (var i = 1; i < order.Count; i++)
            if (rows.Single(r => r.TeamId == order[i - 1]).Rank > rows.Single(r => r.TeamId == order[i]).Rank)
                throw new ArgumentException("Chỉ được phân xử các đội đồng hạng.");
        g.Decision = order; g.DecisionReason = reason.Trim(); g.DecidedBy = actor; g.DecidedAt = DateTimeOffset.UtcNow;
        g.DecisionHistory.Add(new(order.ToList(), reason.Trim(), actor, g.DecidedAt.Value));
    }

    private static void BuildBracket(CupState s, List<(Guid id, string label)> entrants, bool preservePairs = false)
    {
        var size = 2; while (size < entrants.Count) size *= 2;
        var slots = new List<int> { 1, 2 };
        while (slots.Count < size) { var next = slots.Count * 2 + 1; slots = slots.SelectMany(x => new[] { x, next - x }).ToList(); }
        if (preservePairs) slots = Enumerable.Range(1, size).ToList();
        for (var r = 1; size >> r > 0; r++)
            for (var i = 0; i < size >> r; i++)
            {
                var n = new CupNode { Round = r, Position = i };
                if (r == 1)
                {
                    var h = slots[i * 2] - 1; var a = slots[i * 2 + 1] - 1;
                    n.Home = h < entrants.Count ? entrants[h].id : null; n.Away = a < entrants.Count ? entrants[a].id : null;
                    n.HomeSource = h < entrants.Count ? entrants[h].label : "Miễn đấu";
                    n.AwaySource = a < entrants.Count ? entrants[a].label : "Miễn đấu";
                }
                else { n.HomeSource = $"Thắng R{r - 1}/{i * 2 + 1}"; n.AwaySource = $"Thắng R{r - 1}/{i * 2 + 2}"; }
                s.Nodes.Add(n);
            }
        Reconcile(s);
    }

    private static void SetParticipants(CupNode n, Guid? home, Guid? away)
    {
        if (n.Home == home && n.Away == away) return;
        if (n.Matches.Any(m => m.Score != null)) throw new ArgumentException($"Xung đột: trận phụ thuộc R{n.Round}/{n.Position + 1} đã có kết quả. Không thay đổi dữ liệu.");
        n.Home = home; n.Away = away; n.Winner = null; n.Resolved = false;
        foreach (var m in n.Matches) { m.Home = m.Leg == 1 ? home ?? Guid.Empty : away ?? Guid.Empty; m.Away = m.Leg == 1 ? away ?? Guid.Empty : home ?? Guid.Empty; }
    }

    public static void Reconcile(CupState s)
    {
        if (s.Nodes.Count == 0) return;
        var final = s.Nodes.Max(n => n.Round);
        foreach (var n in s.Nodes.OrderBy(n => n.Round).ThenBy(n => n.Position))
        {
            var ready = true;
            if (n.Round > 1)
            {
                var prev = s.Nodes.Where(p => p.Round == n.Round - 1).OrderBy(p => p.Position).ToList();
                var h = prev[n.Position * 2]; var a = prev[n.Position * 2 + 1];
                ready = h.Resolved && a.Resolved;
                SetParticipants(n, h.Resolved ? h.Winner : null, a.Resolved ? a.Winner : null);
            }
            n.Winner = null; n.Resolved = false;
            if (!ready) continue;
            if (n.Home == null || n.Away == null) { n.Winner = n.Home ?? n.Away; n.Resolved = true; continue; }
            var legs = n.Round == final && s.Options.FinalSingle ? 1 : s.Options.Legs;
            if (n.Matches.Count == 0)
                for (var leg = 1; leg <= legs; leg++) n.Matches.Add(new CupMatch { Home = leg == 1 ? n.Home.Value : n.Away.Value, Away = leg == 1 ? n.Away.Value : n.Home.Value, Leg = leg, Round = n.Round });
            if (n.Matches.Any(m => m.Score == null)) continue;
            long hGoals = 0, aGoals = 0;
            foreach (var m in n.Matches) { hGoals += m.Home == n.Home ? m.Score!.Home : m.Score!.Away; aGoals += m.Home == n.Home ? m.Score!.Away : m.Score!.Home; }
            var last = n.Matches[^1]; var score = last.Score!;
            // A correction to either leg can invalidate deciders stored on the return leg.
            if (hGoals != aGoals)
            {
                score.ExtraHome = null; score.ExtraAway = null;
                score.PenaltyHome = null; score.PenaltyAway = null;
            }
            if (hGoals == aGoals && s.Options.ExtraTime && score.ExtraHome != null)
            { hGoals += last.Home == n.Home ? score.ExtraHome.Value : score.ExtraAway!.Value; aGoals += last.Home == n.Home ? score.ExtraAway!.Value : score.ExtraHome.Value; }
            if (hGoals != aGoals)
            {
                score.PenaltyHome = null; score.PenaltyAway = null;
                n.Winner = hGoals > aGoals ? n.Home : n.Away;
            }
            else if ((!s.Options.ExtraTime || score.ExtraHome != null) && score.PenaltyHome != null)
                n.Winner = score.PenaltyHome > score.PenaltyAway ? last.Home : last.Away;
            n.Resolved = n.Winner != null;
        }
        s.Champion = s.Nodes.Single(n => n.Round == final).Winner;
    }

    public static void Enter(CupState s, Guid matchId, CupScore score)
    {
        var before = JsonSerializer.Serialize(s);
        try { EnterCore(s, matchId, score); }
        catch (ArgumentException)
        {
            var saved = JsonSerializer.Deserialize<CupState>(before)!;
            s.Options = saved.Options; s.Seeds = saved.Seeds; s.Groups = saved.Groups;
            s.Nodes = saved.Nodes; s.Champion = saved.Champion; s.QualificationPending = saved.QualificationPending;
            throw;
        }
    }

    private static void EnterCore(CupState s, Guid matchId, CupScore score)
    {
        var group = s.Groups.SingleOrDefault(g => g.Matches.Any(m => m.Id == matchId));
        var node = s.Nodes.SingleOrDefault(n => n.Matches.Any(m => m.Id == matchId));
        var match = group?.Matches.Single(m => m.Id == matchId) ?? node?.Matches.Single(m => m.Id == matchId) ?? throw new ArgumentException("Không tìm thấy trận.");
        if (match.Home == Guid.Empty || match.Away == Guid.Empty) throw new ArgumentException("Chưa xác định đủ hai đội.");
        if (score.Home < 0 || score.Away < 0 || score.ExtraHome < 0 || score.ExtraAway < 0 || score.PenaltyHome < 0 || score.PenaltyAway < 0 ||
            (score.ExtraHome == null) != (score.ExtraAway == null) || (score.PenaltyHome == null) != (score.PenaltyAway == null) ||
            (score.PenaltyHome != null && score.PenaltyHome == score.PenaltyAway)) throw new ArgumentException("Tỷ số cần số nguyên không âm; nhập đủ cặp, luân lưu phải phân thắng thua.");
        if (group != null && (score.ExtraHome != null || score.PenaltyHome != null)) throw new ArgumentException("Vòng bảng không có hiệp phụ/luân lưu.");
        if (node != null)
        {
            if (node.Matches[^1].Id != matchId && (score.ExtraHome != null || score.PenaltyHome != null)) throw new ArgumentException("Chỉ phân thắng thua ở lượt cuối.");
            if (score.ExtraHome != null && !s.Options.ExtraTime) throw new ArgumentException("Điều lệ không dùng hiệp phụ.");
            if (node.Matches.Where(m => m.Id != matchId).Any(m => m.Score == null) && (score.ExtraHome != null || score.PenaltyHome != null)) throw new ArgumentException("Phải đủ lượt trước khi phân thắng thua.");
            long homeGoals = score.Home, awayGoals = score.Away;
            foreach (var other in node.Matches.Where(m => m.Id != matchId && m.Score != null))
            { homeGoals += other.Home == match.Home ? other.Score!.Home : other.Score!.Away; awayGoals += other.Home == match.Home ? other.Score!.Away : other.Score!.Home; }
            if (homeGoals != awayGoals && (score.ExtraHome != null || score.PenaltyHome != null)) throw new ArgumentException("Không nhập hiệp phụ/luân lưu khi tổng tỷ số đã phân thắng thua.");
            var extraH = (long)(score.ExtraHome ?? 0); var extraA = (long)(score.ExtraAway ?? 0);
            if (score.PenaltyHome != null && ((s.Options.ExtraTime && score.ExtraHome == null) || extraH != extraA)) throw new ArgumentException("Luân lưu chỉ sau tổng tỷ số hòa và hiệp phụ hòa theo điều lệ.");
        }
        match.Score = score;
        if (group != null) { group.Decision = null; group.DecisionReason = null; group.DecidedBy = null; group.DecidedAt = null; }
        Reconcile(s);
    }
}
