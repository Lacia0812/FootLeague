/** P21.05: Vietnamese rendering of the my_work payload, one block per role. Used by BASIC answers and sent to the LLM as summaryVi. */
type Row = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any
export function workText(w: Row): string {
    const out: string[] = []; const t = (iso?: string | null) => iso ? new Date(iso).toLocaleString('vi-VN', { timeZone: 'Asia/Ho_Chi_Minh', hour: '2-digit', minute: '2-digit', weekday: 'long', day: '2-digit', month: '2-digit', year: 'numeric' }) : '?';
    if (w.organizer) {
      const ss = w.organizer.seasons as Row[];
      out.push(ss.length ? `Ban tổ chức (${w.organizer.seasonsInScope} mùa được giao):` : `Ban tổ chức: không có việc tồn đọng ở ${w.organizer.seasonsInScope} mùa được giao.`);
      for (const x of ss) out.push(`• ${x.season}: ${[x.registrationsToReview && `${x.registrationsToReview} hồ sơ chờ duyệt`, x.waitingForTeams && `${x.waitingForTeams} hồ sơ đang chờ đội bổ sung`, x.reportsToConfirm && `${x.reportsToConfirm} biên bản chờ xác nhận`,
        x.matchesNotScheduled && `${x.matchesNotScheduled} trận chưa có giờ/sân/tổ trọng tài trong lịch công bố`, x.refereeDeclined && `${x.refereeDeclined} trận trọng tài đã từ chối`, x.scheduleUnpublished && 'lịch chưa công bố'].filter(Boolean).join(', ')}.`);
    }
    if (w.teamManager) {
      const regs = w.teamManager.registrations as Row[]; const ls = w.teamManager.upcomingLineups as Row[];
      out.push('Quản lý đội:');
      for (const r of regs) out.push(`• Hồ sơ ${r.team} – ${r.season}: ${r.status}${r.reason ? ` (lý do: ${r.reason})` : ''}.`);
      for (const [i, l] of ls.entries()) out.push(`• ${i === 0 ? 'TRẬN GẦN NHẤT' : 'Sau đó'}: ${l.match} lúc ${t(l.kickoff)}: ${l.locked ? 'đội hình đã khóa' : l.submitted ? 'đã nộp đội hình' : `chưa nộp đội hình, hạn ${t(l.deadline)}`}${l.issues.length ? `; lỗi: ${l.issues.join('; ')}` : ''}${l.suspendedPlayers.length ? `; đang treo giò: ${l.suspendedPlayers.join(', ')}` : ''}.`);
      if (!regs.length && !ls.length) out.push('• Không có hồ sơ hay trận sắp tới cần xử lý.');
    }
    if (w.referee) {
      const r = w.referee;
      out.push(`Trọng tài: ${r.upcoming.length ? `${r.upcomingTotal ?? r.upcoming.length} trận sắp tới${r.unanswered ? `, ${r.unanswered} trận chưa xác nhận Nhận/Từ chối` : ''}` : 'không có trận sắp tới'}.`);
      if (r.upcoming.length) out.push(`• TRẬN GẦN NHẤT: ${r.upcoming[0].match} lúc ${t(r.upcoming[0].kickoff)} — ${r.upcoming[0].answer}.`);
      for (const m of (r.upcoming as Row[]).slice(1)) out.push(`• Sau đó: ${m.match} lúc ${t(m.kickoff)} — ${m.answer}.`);
      for (const m of r.live as Row[]) out.push(`• Đang điều hành: ${m.match}.`);
      for (const m of r.reportToSubmit as Row[]) out.push(`• Cần nộp biên bản: ${m.match}.`);
    }
    if (w.admin) out.push(`Quản trị: ${(w.admin.pages as Row[]).map(p => `${p.page} — ${p.does}`).join(' ')} ${w.admin.note}`);
    if (!out.length) out.push(String(w.note ?? 'Không có việc cần xử lý.'));
    out.push('Trợ lý chỉ tra cứu; hãy mở màn hình tương ứng để tự thao tác.');
    return out.join('\n');
}
