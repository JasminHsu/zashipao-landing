"use client";

import { useEffect, useId, useRef, useState } from 'react';
import { browserAuth } from '@/lib/supabase/browser';
import { taskOverview, overviewDate, type OverviewBooking } from '@/lib/taskOverview';
import { formatSessionTime } from '@/lib/timeZone';
import { useSharedTasks } from './useSharedTasks';
import { useTimeZone } from './TimeZoneProvider';

const labels = ['今天已安排', '本週已完成', '本週有行動'];
export function TaskOverview() {
  const [tasks, , sync] = useSharedTasks();
  const zone = useTimeZone();
  const [now, setNow] = useState(Date.now);
  const [bookings, setBookings] = useState<OverviewBooking[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(false);
  const [revision, setRevision] = useState(0);
  const [selected, setSelected] = useState(0);
  const dialog = useRef<HTMLDialogElement>(null);
  const titleId = useId();
  useEffect(() => {
    const refresh = () => { setNow(Date.now()); setRevision(value => value + 1); };
    const timer = window.setInterval(() => setNow(Date.now()), 60000);
    window.addEventListener('focus', refresh);
    window.addEventListener('zashipao-bookings-updated', refresh);
    return () => { clearInterval(timer); window.removeEventListener('focus', refresh); window.removeEventListener('zashipao-bookings-updated', refresh); };
  }, []);
  const currentDay = overviewDate(now, zone.timeZone);
  useEffect(() => {
    let alive = true;
    setBookings([]); setLoading(true); setError(false);
    if (!sync.userId) return () => { alive = false; };
    void (async () => {
      try {
        const { data, error } = await browserAuth().from('bookings')
          .select('id,sessions!inner(title,starts_at,ends_at),booking_tasks(task_id)')
          .eq('user_id', sync.userId!).gt('sessions.ends_at', new Date().toISOString())
          .lt('sessions.starts_at', new Date(Date.now() + 48 * 3600000).toISOString());
        if (error) throw error;
        if (alive) setBookings((data || []) as unknown as OverviewBooking[]);
      } catch { if (alive) setError(true); }
      finally { if (alive) setLoading(false); }
    })();
    return () => { alive = false; };
  }, [sync.userId, revision, currentDay]);
  // Recalculate against the current clock when fresh task data arrives, too.
  // A completion timestamp can be newer than the last minute timer tick.
  const data = taskOverview(tasks, bookings, Math.max(now, Date.now()), zone.timeZone);
  const ready = zone.ready && !zone.loading && !sync.loading && !sync.error && !!sync.userId;
  const counts = [loading || error ? null : data.scheduled.length, data.completed.length, data.activeDays.size];
  return <>
    <div className="mt-4 grid shrink-0 grid-cols-3 gap-2 text-center text-sm">
      {labels.map((label, index) => <button key={label} type="button" disabled={!ready}
        onClick={() => { setSelected(index); dialog.current?.showModal(); }}
        className="cursor-pointer rounded-xl border border-border bg-cream px-3 py-3 transition-colors hover:border-forest hover:bg-[#EFF7F2] focus-visible:outline-2 focus-visible:outline-forest disabled:cursor-default">
        <span className="block text-2xl font-bold text-forest">{ready && counts[index] !== null ? counts[index] : '—'}<span className="ml-1 text-xs font-normal">{index === 2 ? '天' : '件'}</span></span>
        <span className="mt-1 block whitespace-nowrap text-muted">{label}</span>
      </button>)}
    </div>
    <dialog ref={dialog} aria-labelledby={titleId} onClick={event => {
      if (event.target !== event.currentTarget) return;
      const bounds = event.currentTarget.getBoundingClientRect();
      if (event.clientX < bounds.left || event.clientX > bounds.right || event.clientY < bounds.top || event.clientY > bounds.bottom) {
        event.currentTarget.close();
      }
    }} className="w-[calc(100%-2rem)] max-w-lg rounded-2xl border border-border bg-paper p-5 text-ink shadow-xl backdrop:bg-black/35">
      <div className="flex items-center justify-between gap-3"><h2 id={titleId} className="text-xl font-bold">{labels[selected]}</h2><button type="button" onClick={() => dialog.current?.close()} className="rounded-lg px-3 py-2 text-muted hover:bg-cream" aria-label="關閉明細">✕</button></div>
      <p className="mt-1 text-sm text-muted">{selected === 0 ? data.today : `${data.days[0]} ～ ${data.days[6]}`} · {zone.timeZone}</p>
      <div className="mt-5 max-h-[60vh] overflow-y-auto">
        {selected === 0 ? loading ? <p role="status">正在讀取今天的安排…</p> : error ? <p role="alert">暫時無法讀取安排。<button className="ml-2 underline" onClick={() => setRevision(value => value + 1)}>重試</button></p> : data.scheduled.length ? <ul className="divide-y divide-border">{data.scheduled.map(({ task, booking }) => <li key={task.id} className="py-3"><p className="font-bold">{task.title}</p><a href={`/my-sessions#${booking.id}`} className="mt-1 inline-block text-sm text-forest underline">{formatSessionTime(booking.sessions!.starts_at, zone.timeZone)} · {booking.sessions!.title} →</a></li>)}</ul> : <p className="text-muted">今天還沒有待處理的場次安排，挑一件小事，替它留點時間吧。</p> : null}
        {selected === 1 ? data.groups.length ? <ul className="divide-y divide-border">{data.groups.map((group, index) => <li key={index} className="py-3"><p className="font-bold">{group.title}{group.count > 1 ? ` × ${group.count}` : ''}</p><p className="mt-1 text-sm text-muted">{[...new Set(group.dates)].sort().map(date => date.slice(5).replace('-', '/')).join('、')} 完成</p></li>)}</ul> : <p className="text-muted">這週還沒有完成紀錄，從一件小事開始就好。</p> : null}
        {selected === 2 ? <><div className="grid grid-cols-7 gap-1 text-center">{data.days.map((day, index) => <div key={day} className={`rounded-lg py-3 text-sm ${data.activeDays.has(day) ? 'bg-forest text-white' : 'bg-cream text-muted'}`}><div>{['一','二','三','四','五','六','日'][index]}</div><div className="my-2">{Number(day.slice(8))}</div><div aria-label={data.activeDays.has(day) ? '有完成待辦' : '尚無完成紀錄'}>{data.activeDays.has(day) ? '✓' : '·'}</div></div>)}</div><p className="mt-4 text-sm text-muted">{data.activeDays.size ? `這週有 ${data.activeDays.size} 天完成了至少一件小事。` : '完成一件小事，就為今天留下一個記號。'}</p></> : null}
      </div>
      <p className="mt-5 border-t border-border pt-3 text-xs leading-relaxed text-muted">{selected === 0 ? '只計入今天尚未結束的場次中，未完成的待辦。相同待辦計一次。' : '以實際完成時間計算，包含單次與重複待辦；略過不計入，取消完成後會扣除。'} 統計不隨下方日期範圍改變。</p>
    </dialog>
  </>;
}
