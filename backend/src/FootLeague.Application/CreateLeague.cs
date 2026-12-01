namespace FootLeague.Application;

public sealed record CreateLeague(string? Name, string? StartsOn, string? EndsOn,
    int MatchDurationMinutes = 105, int SlotBufferMinutes = 0, int MinimumRestMinutes = 0,
    string FormatCode = "DOUBLE_ROUND_ROBIN", CupOptions? Cup = null)
{
    public Dictionary<string, string[]> Validate(out DateOnly start, out DateOnly end)
    {
        var errors = new Dictionary<string, string[]>();
        if (string.IsNullOrWhiteSpace(Name) || Name.Trim().Length > 200)
            errors["name"] = ["Nhập tên giải từ 1 đến 200 ký tự."];
        if (!DateOnly.TryParseExact(StartsOn, "yyyy-MM-dd", out start))
            errors["startsOn"] = ["Nhập ngày bắt đầu theo năm-tháng-ngày."];
        if (!DateOnly.TryParseExact(EndsOn, "yyyy-MM-dd", out end) || end < start)
            errors["endsOn"] = ["Ngày kết thúc phải hợp lệ và từ ngày bắt đầu trở đi."];
        if (FormatCode is not ("DOUBLE_ROUND_ROBIN" or "KNOCKOUT" or "GROUP_KNOCKOUT")) errors["formatCode"] = ["Thể thức không hợp lệ."];
        if (Cup != null && (Cup.Legs is not (1 or 2) || Cup.GroupCount < 2 || Cup.GroupCount > 64 || Cup.QualifyPerGroup < 1 || Cup.QualifyPerGroup > 64))
            errors["cup"] = ["Cấu hình cúp không hợp lệ."];
        if (MatchDurationMinutes is < 1 or > short.MaxValue) errors["matchDurationMinutes"] = ["Nhập số phút từ 1 đến 32767."];
        if (SlotBufferMinutes is < 0 or > short.MaxValue) errors["slotBufferMinutes"] = ["Nhập số phút từ 0 đến 32767."];
        if (MinimumRestMinutes < 0) errors["minimumRestMinutes"] = ["Nhập số phút không âm."];
        return errors;
    }
}
