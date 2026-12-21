export const ATTENDANCE_SYNC_GRACE_MS = 30000;

export function shouldWarnAttendanceUnavailable(status: unknown, connectedAt: number, now = Date.now()) {
  return status === 'unavailable' && now - connectedAt >= ATTENDANCE_SYNC_GRACE_MS;
}
