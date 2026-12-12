export type PreviewRule = {
  cadence_unit: 'day' | 'week' | 'month'; interval_count: number; target_count: number;
  starts_on: string; ends_on: string | null;
  pending_rule?: { effective_on: string; cadence_unit: 'day' | 'week' | 'month'; interval_count: number; target_count: number } | null;
};
// Pure calendar arithmetic: previewing never creates task IDs or writes records.
export function recurringPreview(rule: PreviewRule, date: string) {
  const pending = rule.pending_rule;
  const r = pending && date >= pending.effective_on ? { ...rule, ...pending, starts_on: pending.effective_on } : rule;
  if (date < r.starts_on || (r.ends_on && date > r.ends_on)) return null;
  const anchor = new Date(`${r.starts_on}T00:00:00Z`), day = new Date(`${date}T00:00:00Z`);
  if (!Number.isFinite(day.getTime()) || !Number.isFinite(anchor.getTime())) return null;
  const iso = (d: Date) => d.toISOString().slice(0, 10);
  let start: Date, end: Date;
  if (r.cadence_unit === 'month') {
    const month = (offset: number) => {
      const first = new Date(Date.UTC(anchor.getUTCFullYear(), anchor.getUTCMonth() + offset, 1));
      const last = new Date(Date.UTC(first.getUTCFullYear(), first.getUTCMonth() + 1, 0)).getUTCDate();
      first.setUTCDate(Math.min(anchor.getUTCDate(), last)); return first;
    };
    const months = (day.getUTCFullYear() - anchor.getUTCFullYear()) * 12 + day.getUTCMonth() - anchor.getUTCMonth();
    let bucket = Math.floor(months / r.interval_count);
    if (month(bucket * r.interval_count) > day) bucket--;
    start = month(bucket * r.interval_count); end = month((bucket + 1) * r.interval_count);
    end.setUTCDate(end.getUTCDate() - 1);
  } else {
    const days = r.interval_count * (r.cadence_unit === 'week' ? 7 : 1);
    const bucket = Math.floor((day.getTime() - anchor.getTime()) / 86400000 / days);
    start = new Date(anchor.getTime() + bucket * days * 86400000);
    end = new Date(start.getTime() + (days - 1) * 86400000);
  }
  return { start: iso(start), end: r.ends_on && r.ends_on < iso(end) ? r.ends_on : iso(end), target: r.target_count };
}

export function recurringRangePreview(rule: PreviewRule, from: string, to: string, limit = 200) {
  const periods: NonNullable<ReturnType<typeof recurringPreview>>[] = [];
  let cursor = from < rule.starts_on ? rule.starts_on : from;
  const end = rule.ends_on && rule.ends_on < to ? rule.ends_on : to;
  while (cursor <= end && periods.length < limit) {
    const period = recurringPreview(rule, cursor);
    if (!period) break;
    periods.push(period);
    const next = new Date(`${period.end}T00:00:00Z`);
    next.setUTCDate(next.getUTCDate() + 1);
    cursor = next.toISOString().slice(0, 10);
  }
  return { periods, hasMore: cursor <= end };
}
