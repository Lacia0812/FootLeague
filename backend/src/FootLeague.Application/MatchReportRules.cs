namespace FootLeague.Application;

public sealed class ReportDocument
{
    public List<Guid> HomeLineup { get; set; } = [];
    public List<Guid> AwayLineup { get; set; } = [];
    public List<ReportEvent> Events { get; set; } = [];
}
public sealed class ReportEvent
{
    public Guid Id { get; set; }
    public string Type { get; set; } = "";
    public int Minute { get; set; }
    public Guid PlayerId { get; set; }
    public Guid? RelatedPlayerId { get; set; }
    public Guid? GoalEventId { get; set; }
}
public sealed record ReportPlayer(Guid Id, Guid TeamId);
public sealed class ReportPlayerTotal(Guid id, Guid team)
{
    public Guid PlayerId { get; } = id;
    public Guid TeamId { get; } = team;
    public int Goals { get; set; }
    public int OwnGoals { get; set; }
    public int Assists { get; set; }
    public int YellowCards { get; set; }
    public int RedCards { get; set; }
}
public sealed record ReportTotals(int Home, int Away, List<ReportPlayerTotal> Players);
public static class MatchReportRules
{
    public static ReportTotals Evaluate(ReportDocument doc, Guid home, Guid away, IReadOnlyList<ReportPlayer> roster, bool submit)
    {
        if (doc.HomeLineup == null || doc.AwayLineup == null || doc.Events == null || doc.Events.Count > 1000)
            throw new ArgumentException("Danh sách đội hình/sự kiện không hợp lệ (tối đa 1.000 sự kiện).");
        if (submit && (doc.HomeLineup.Count == 0 || doc.AwayLineup.Count == 0))
            throw new ArgumentException("Chọn danh sách thi đấu cho cả hai đội trước khi gửi.");
        var players = roster.ToDictionary(p => p.Id);
        var selected = doc.HomeLineup.Concat(doc.AwayLineup).ToList();
        if (selected.Distinct().Count() != selected.Count || doc.HomeLineup.Any(id => !players.TryGetValue(id, out var p) || p.TeamId != home) ||
            doc.AwayLineup.Any(id => !players.TryGetValue(id, out var p) || p.TeamId != away))
            throw new ArgumentException("Chỉ chọn cầu thủ đã duyệt của đúng đội, mỗi người một lần.");
        if (doc.Events.Any(e => e == null || e.Id == Guid.Empty) || doc.Events.Select(e => e.Id).Distinct().Count() != doc.Events.Count)
            throw new ArgumentException("Mã sự kiện không được trống hoặc trùng.");
        var totals = selected.ToDictionary(id => id, id => new ReportPlayerTotal(id, players[id].TeamId));
        var h = 0; var a = 0;
        var assisted = new HashSet<Guid>();
        foreach (var e in doc.Events)
        {
            if (e.Minute is < 0 or > 180 || !totals.TryGetValue(e.PlayerId, out var player))
                throw new ArgumentException("Phút phải từ 0–180; cầu thủ phải có trong danh sách thi đấu.");
            if (e.Type != "SUBSTITUTION" && e.RelatedPlayerId != null || e.Type != "ASSIST" && e.GoalEventId != null)
                throw new ArgumentException("Tham chiếu sự kiện/cầu thủ không đúng loại.");
            switch (e.Type)
            {
                case "GOAL": case "OWN_GOAL":
                    var scoringHome = player.TeamId == home;
                    if (e.Type == "OWN_GOAL") { scoringHome = !scoringHome; player.OwnGoals++; }
                    else player.Goals++;
                    if (scoringHome) h++; else a++;
                    break;
                case "YELLOW": player.YellowCards++; break;
                case "RED": player.RedCards++; break;
                case "ASSIST":
                    var goal = doc.Events.SingleOrDefault(g => g.Id == e.GoalEventId && g.Type == "GOAL");
                    if (goal == null || goal.PlayerId == e.PlayerId || !totals.TryGetValue(goal.PlayerId, out var scorer) ||
                        scorer.TeamId != player.TeamId || goal.Minute != e.Minute || !assisted.Add(goal.Id))
                        throw new ArgumentException("Kiến tạo phải gắn với một bàn hợp lệ cùng đội, cùng phút, khác người ghi; mỗi bàn tối đa một kiến tạo.");
                    player.Assists++;
                    break;
                case "SUBSTITUTION":
                    if (e.RelatedPlayerId == e.PlayerId || e.RelatedPlayerId == null || !totals.TryGetValue(e.RelatedPlayerId.Value, out var incoming) || incoming.TeamId != player.TeamId)
                        throw new ArgumentException("Thay người cần hai cầu thủ khác nhau trong danh sách thi đấu cùng đội.");
                    break;
                default: throw new ArgumentException("Loại sự kiện không hợp lệ.");
            }
        }
        return new(h, a, totals.Values.ToList());
    }
}
