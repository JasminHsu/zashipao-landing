import type { Task } from '@/components/taskStore';
export const calendarDays = (a: string, b: string) => Math.abs(Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86400000 + 1;
export function allowedTaskRange(start: string, end: string, maxDate?: string, maxDays?: number) {
  return start <= end && Number.isFinite(calendarDays(start, end)) && (!maxDate || end <= maxDate) && (!maxDays || calendarDays(start, end) <= maxDays);
}
export function taskGroupRank(tasks: Pick<Task, 'completed' | 'archived'>[]) {
  if (tasks.length && tasks.every(task => task.completed)) return 2;
  if (tasks.length && tasks.every(task => task.completed || task.archived)) return 1;
  return 0;
}
export const occurrenceKey = (task: Task) => `${task.recurringGoalId ?? task.weeklyGoalId}/${task.periodStart ?? task.occurrenceWeek}/${task.occurrenceNumber}`;
