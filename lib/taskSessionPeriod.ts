import type { Task } from '@/components/taskStore';
import { browserAuth } from './supabase/browser';
export type TaskPeriod = { start: string; end: string; timeZone: string };
export function matchesTaskPeriods(startsAt: string, periods: TaskPeriod[]) {
  const instant = new Date(startsAt);
  if (!Number.isFinite(instant.getTime())) return false;
  return periods.every(period => {
    const day = new Intl.DateTimeFormat('en-CA', { timeZone: period.timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(instant);
    return day >= period.start && day <= period.end;
  });
}
export async function loadTaskPeriods(tasks: Task[], userId: string): Promise<TaskPeriod[]> {
  const recurring = tasks.filter(task => task.recurringGoalId || task.weeklyGoalId);
  if (!recurring.length) return [];
  const ids = [...new Set(recurring.map(task => task.recurringGoalId ?? task.weeklyGoalId!))];
  const { data, error } = await browserAuth().from('recurring_goals').select('id,time_zone').eq('user_id', userId).in('id', ids);
  if (error) throw error;
  return recurring.map(task => {
    const rule = data?.find(goal => goal.id === (task.recurringGoalId ?? task.weeklyGoalId));
    const start = task.periodStart ?? task.occurrenceWeek;
    const end = task.periodEnd;
    if (!rule || !start || !end) throw new Error('TASK_PERIOD_UNAVAILABLE');
    return { start, end, timeZone: rule.time_zone };
  });
}

export function hasPeriodStarted(period: TaskPeriod, now = new Date()) {
  const today = new Intl.DateTimeFormat('en-CA', { timeZone: period.timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(now);
  return period.start <= today;
}
export async function loadStartedTaskIds(tasks: Task[], userId: string) {
  const recurring = tasks.filter(task => task.recurringGoalId || task.weeklyGoalId);
  const periods = await loadTaskPeriods(recurring, userId);
  const started = new Set(recurring.filter((_, index) => hasPeriodStarted(periods[index])).map(task => task.id));
  return tasks.filter(task => !(task.recurringGoalId || task.weeklyGoalId) || started.has(task.id)).map(task => task.id);
}
