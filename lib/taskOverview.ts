import type { Task } from '@/components/taskStore';

export type OverviewBooking = { id: string; sessions: { title: string; starts_at: string; ends_at: string } | null; booking_tasks: { task_id: number }[] };
export function overviewDate(value: string | number, timeZone: string) {
  return new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(value));
}
export function taskOverview(tasks: Task[], bookings: OverviewBooking[], now: number, timeZone: string) {
  const today = overviewDate(now, timeZone);
  const anchor = new Date(`${today}T12:00:00Z`);
  anchor.setUTCDate(anchor.getUTCDate() - (anchor.getUTCDay() + 6) % 7);
  const days = Array.from({ length: 7 }, (_, index) => new Date(anchor.getTime() + index * 86400000).toISOString().slice(0, 10));
  const completed = tasks.filter(task => task.completed && task.completedAt && Number.isFinite(Date.parse(task.completedAt)) && Date.parse(task.completedAt) <= now && days.includes(overviewDate(task.completedAt, timeZone)));
  const activeDays = new Set(completed.map(task => overviewDate(task.completedAt!, timeZone)));
  const scheduled = bookings.filter(booking => booking.sessions && overviewDate(booking.sessions.starts_at, timeZone) === today && Date.parse(booking.sessions.ends_at) > now)
    .sort((a, b) => a.sessions!.starts_at.localeCompare(b.sessions!.starts_at))
    .flatMap(booking => booking.booking_tasks.flatMap(item => {
      const task = tasks.find(task => task.id === Number(item.task_id));
      return task && !task.completed && !task.archived && !task.skippedAt ? [{ task, booking }] : [];
    })).filter((item, index, all) => all.findIndex(other => other.task.id === item.task.id) === index);
  const groups = new Map<string, { title: string; count: number; dates: string[] }>();
  for (const task of completed) {
    const key = task.recurringGoalId || task.weeklyGoalId || `task:${task.id}`;
    const group = groups.get(key) || { title: task.title, count: 0, dates: [] };
    group.count++;
    group.dates.push(overviewDate(task.completedAt!, timeZone));
    groups.set(key, group);
  }
  return { today, days, completed, activeDays, scheduled, groups: [...groups.values()] };
}
