'use client';
import Link from 'next/link';
import { loadTaskPeriods, matchesTaskPeriods } from '@/lib/taskSessionPeriod';
import { useEffect, useState, useRef } from 'react';
import { browserAuth } from '@/lib/supabase/browser';
import { formatSessionDate, formatSessionTime, timeZoneAbbreviation } from '@/lib/timeZone';
import { useSharedTasks } from './useSharedTasks';
import { useTimeZone } from './TimeZoneProvider';
type Assignment = { booking_id: string; bookings: { sessions: { starts_at: string } | null } | null };
export function TaskSessionBadge({ taskId, inline = false }: { taskId: number; inline?: boolean }) {
  const { timeZone } = useTimeZone();
  const [tasks, , sync] = useSharedTasks();
  const task = tasks.find(item => item.id === taskId);
  const canMove = !!task && !task.completed;
  const [items, setItems] = useState<Assignment[]>([]);
  const dialog = useRef<HTMLDialogElement>(null);
  const [source, setSource] = useState('');
  const [choices, setChoices] = useState<{ id: string; sessions: { title: string; room_kind: string; starts_at: string } }[]>([]);
  const [target, setTarget] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const lock = useRef(false);
  async function open(sourceId: string) {
    if (!canMove) return;
    setSource(sourceId); setTarget(''); setError(''); setChoices([]); setBusy(true); dialog.current?.showModal();
    try {
      const result = await browserAuth().from('bookings').select('id,sessions(title,starts_at,room_kind)').eq('user_id', sync.userId!);
      if (result.error) throw result.error;
      const periods = await loadTaskPeriods([task!], sync.userId!);
      setChoices((result.data as unknown as typeof choices).filter(b => b.id !== sourceId && b.sessions && Date.parse(b.sessions.starts_at) > Date.now() && matchesTaskPeriods(b.sessions.starts_at, periods)).sort((a,b) => a.sessions.starts_at.localeCompare(b.sessions.starts_at)));
    } catch { setError('無法載入場次，請關閉後重試。'); }
    finally { setBusy(false); }
  }
  async function move() {
    if (!canMove || lock.current || busy || !target || !sync.userId) return;
    lock.current = true; setBusy(true); setError('');
    try {
      const periods = await loadTaskPeriods([task!], sync.userId);
      const booking = choices.find(item => item.id === target);
      if (!booking || !matchesTaskPeriods(booking.sessions.starts_at, periods)) throw new Error('TASK_OUTSIDE_PERIOD');
      const result = await browserAuth().rpc('move_booking_task', { p_source: source, p_target: target, p_task_id: taskId });
      if (result.error) throw result.error;
      setNotice('已更換場次'); dialog.current?.close();
    } catch (cause) {
      setError((cause as { message?: string }).message === 'TASK_OUTSIDE_PERIOD' ? '場次日期不符合待辦期間，請重新選擇。' : (cause as { code?: string }).code === 'PGRST202' ? '更換場次功能等待資料庫更新，原安排未變更。' : '無法更換，請確認場次尚未開始並重試。');
    } finally {
      window.dispatchEvent(new Event('zashipao-bookings-updated'));
      lock.current = false; setBusy(false);
    }
  }
  useEffect(() => {
    if (!canMove) dialog.current?.close();
  }, [canMove]);
  useEffect(() => {
    if (!notice) return;
    const timer = window.setTimeout(() => setNotice(''), 4000);
    return () => window.clearTimeout(timer);
  }, [notice]);
  useEffect(() => {
    let active = true;
    setItems([]);
    if (!sync.userId) return;
    const load = async () => {
      const { data, error } = await browserAuth().from('booking_tasks').select('booking_id,bookings(sessions(starts_at))').eq('user_id', sync.userId!).eq('task_id', taskId);
      if (active) setItems(error ? [] : (data as unknown as Assignment[]).filter(item => item.bookings?.sessions && Date.parse(item.bookings.sessions.starts_at) > Date.now()));
    };
    void load();
    window.addEventListener('focus', load);
    window.addEventListener('zashipao-bookings-updated', load);
    return () => { active = false; window.removeEventListener('focus', load); window.removeEventListener('zashipao-bookings-updated', load); };
  }, [taskId, sync.userId]);
  return <div className={inline ? "flex min-w-0 flex-wrap items-center gap-x-3 gap-y-1" : undefined}>{items.map(item => <div key={item.booking_id} className={`${inline ? "" : "mt-2"} flex flex-wrap items-center gap-x-3 gap-y-1 text-xs`}>
    {task?.completed ? <span className="font-medium text-muted">安排場次：{formatSessionDate(item.bookings!.sessions!.starts_at, timeZone)} {formatSessionTime(item.bookings!.sessions!.starts_at, timeZone)} {timeZoneAbbreviation(timeZone, item.bookings!.sessions!.starts_at)}</span> : <Link href={`/my-sessions#${item.booking_id}`} className="font-medium text-lavender hover:underline">已排入 {formatSessionDate(item.bookings!.sessions!.starts_at, timeZone)} {formatSessionTime(item.bookings!.sessions!.starts_at, timeZone)} {timeZoneAbbreviation(timeZone, item.bookings!.sessions!.starts_at)} →</Link>}
    {canMove ? <button type="button" onClick={() => void open(item.booking_id)} className="min-h-8 rounded px-2 font-bold text-forest hover:bg-forest-lt focus-visible:outline-forest" aria-label={`更換 ${formatSessionDate(item.bookings!.sessions!.starts_at, timeZone)} 的待辦安排`}>更換</button> : null}
  </div>)}
    {notice ? <p role="status" className="mt-1 text-xs text-forest">{notice}</p> : null}
    <dialog ref={dialog} onCancel={event => { if (busy) event.preventDefault(); }} className="w-[calc(100%-2rem)] max-w-lg rounded-xl border border-border bg-paper p-5 text-ink shadow-xl backdrop:bg-black/35">
      <h2 className="text-xl font-bold">更換安排場次</h2>
      <p className="mt-2 text-sm text-muted">將這筆待辦從原場次移到新場次，預約不變。</p>
      {busy && !choices.length ? <p role="status" className="my-4">載入中…</p> : null}
      {!busy && !error && !choices.length ? <p className="my-4 text-sm">目前沒有其他符合待辦期間、且尚未開始的預約。</p> : null}
      <div className="my-4 max-h-72 space-y-2 overflow-auto">{choices.map(booking => <label key={booking.id} className="flex cursor-pointer items-center gap-3 rounded-lg border border-border p-3">
        <input type="radio" name={`move-task-${taskId}`} checked={target === booking.id} onChange={() => setTarget(booking.id)} disabled={busy} className="accent-forest" />
        <span><span className="flex flex-wrap items-center gap-2"><strong>{booking.sessions.title}</strong><span className="rounded bg-forest-lt px-2 py-0.5 text-xs font-semibold text-forest">{booking.sessions?.room_kind === 'hosted' ? '主持房' : '安靜房'}</span></span><span className="block text-sm text-muted">{formatSessionDate(booking.sessions.starts_at, timeZone)} {formatSessionTime(booking.sessions.starts_at, timeZone)} {timeZoneAbbreviation(timeZone, booking.sessions.starts_at)}</span></span>
      </label>)}</div>
      {error ? <p role="alert" className="my-3 text-sm text-terracotta">{error}</p> : null}
      <div className="flex justify-end gap-2"><button type="button" disabled={busy} onClick={() => dialog.current?.close()} className="min-h-11 rounded-lg border border-border px-4">取消</button><button type="button" disabled={!canMove || busy || !target} onClick={() => void move()} className="min-h-11 rounded-lg bg-forest px-4 font-bold text-white disabled:opacity-40">{busy ? '處理中…' : '確認更換'}</button></div>
    </dialog>
  </div>;
}
