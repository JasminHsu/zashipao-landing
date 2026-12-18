'use client';

import { allowedTaskRange, calendarDays } from '@/lib/taskViewRules';
import { useEffect, useRef, useState } from 'react';

function iso(date: Date) {
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
}
function parse(value: string) { return new Date(`${value}T12:00:00`); }
function label(value: string) { const d = parse(value); return `${d.getFullYear()}/${d.getMonth() + 1}/${d.getDate()}`; }

export function DateRangePicker({ start, end, maxDate, maxDays, singleDate = false, onChange }: { start: string; end: string; maxDate?: string; maxDays?: number; singleDate?: boolean; onChange: (start: string, end: string) => void }) {
  const root = useRef<HTMLDivElement>(null);
  const trigger = useRef<HTMLButtonElement>(null);
  const [open, setOpen] = useState(false);
  const [month, setMonth] = useState(() => parse(start));
  const [draftStart, setDraftStart] = useState(start);
  const [draftEnd, setDraftEnd] = useState(end);
  const [choosingEnd, setChoosingEnd] = useState(false);
  const [hover, setHover] = useState('');
  useEffect(() => {
    if (!open) return;
    const outside = (event: PointerEvent) => { if (!root.current?.contains(event.target as Node)) setOpen(false); };
    const escape = (event: KeyboardEvent) => { if (event.key === 'Escape') { setOpen(false); trigger.current?.focus(); } };
    document.addEventListener('pointerdown', outside);
    document.addEventListener('keydown', escape);
    root.current?.querySelector<HTMLButtonElement>('[data-day][aria-pressed="true"]')?.focus();
    return () => { document.removeEventListener('pointerdown', outside); document.removeEventListener('keydown', escape); };
  }, [open]);
  function apply(from = draftStart, to = draftEnd) { if (!allowedTaskRange(from, to, maxDate, maxDays)) return; onChange(from, to); setOpen(false); trigger.current?.focus(); }
  function pick(value: string) {
    if (singleDate) {
      if (maxDate && value > maxDate) return;
      apply(value, value);
      return;
    }
    if ((maxDate && value > maxDate) || (choosingEnd && maxDays && calendarDays(value, draftStart) > maxDays)) return;
    if (!choosingEnd) { setDraftStart(value); setDraftEnd(value); setChoosingEnd(true); }
    else { setDraftStart(value < draftStart ? value : draftStart); setDraftEnd(value < draftStart ? draftStart : value); setChoosingEnd(false); }
    setHover('');
  }
  function shortcut(kind: 'today' | 'week' | 'month') {
    const from = new Date(), to = new Date();
    if (kind === 'week') { from.setDate(from.getDate() - (from.getDay() + 6) % 7); to.setTime(from.getTime()); to.setDate(to.getDate() + 6); }
    if (kind === 'month') { from.setDate(1); to.setMonth(to.getMonth() + 1, 0); }
    apply(iso(from), singleDate ? iso(from) : iso(to));
  }
  const first = new Date(month.getFullYear(), month.getMonth(), 1, 12);
  const offset = (first.getDay() + 6) % 7;
  const days = new Date(month.getFullYear(), month.getMonth() + 1, 0).getDate();
  const previewEnd = choosingEnd && hover ? hover : draftEnd;
  const low = draftStart < previewEnd ? draftStart : previewEnd;
  const high = draftStart < previewEnd ? previewEnd : draftStart;
  return <div ref={root} className="relative">
    <button ref={trigger} type="button" aria-haspopup="dialog" aria-expanded={open} aria-label={`查看日期：${label(start)}${end !== start ? ` 至 ${label(end)}` : ''}`} onClick={() => {
      if (!open) { setDraftStart(start); setDraftEnd(end); setMonth(parse(start)); setChoosingEnd(false); setHover(''); }
      setOpen(value => !value);
    }} className="inline-flex min-h-11 items-center gap-2 rounded-lg border border-border bg-white px-4 text-sm font-semibold text-ink hover:border-forest focus-visible:outline-forest">
      <svg aria-hidden="true" className="size-4 text-forest" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7"><rect x="3" y="5" width="18" height="16" rx="2"/><path d="M16 3v4M8 3v4M3 11h18"/></svg>
      {label(start)}{end !== start ? `–${label(end)}` : ''}<span aria-hidden="true" className="text-muted">▾</span>
    </button>
    {open ? <div role="dialog" aria-label={singleDate ? '選擇查看日期' : '選擇查看日期或日期區間'} className="absolute right-0 top-full z-30 mt-2 w-[320px] max-w-[calc(100vw-2rem)] rounded-xl border border-border bg-paper p-4 shadow-xl">
      <div className="mb-3 flex gap-2">{(singleDate ? (['today'] as const) : (['today', 'week', 'month'] as const)).map(kind => <button key={kind} type="button" onClick={() => shortcut(kind)} className="min-h-10 flex-1 rounded-lg bg-cream text-sm font-semibold text-forest hover:bg-forest-lt">{{ today: '今天', week: '本週', month: '本月' }[kind]}</button>)}</div>
      <div className="flex items-center justify-between">
        <button type="button" aria-label="上一個月" onClick={() => setMonth(new Date(month.getFullYear(), month.getMonth() - 1, 1, 12))} className="size-10 rounded-lg hover:bg-cream disabled:opacity-30 disabled:cursor-not-allowed">‹</button>
        <span aria-live="polite" className="text-sm font-bold">{month.getFullYear()} 年 {month.getMonth() + 1} 月</span>
        <button type="button" aria-label="下一個月" disabled={!!maxDate && iso(new Date(month.getFullYear(), month.getMonth() + 1, 1, 12)) > maxDate} onClick={() => setMonth(new Date(month.getFullYear(), month.getMonth() + 1, 1, 12))} className="size-10 rounded-lg hover:bg-cream disabled:opacity-30 disabled:cursor-not-allowed">›</button>
      </div>
      <div className="grid grid-cols-7 text-center text-xs text-muted">{['一','二','三','四','五','六','日'].map(day => <span key={day} className="py-2">{day}</span>)}</div>
      <div className="grid grid-cols-7" onMouseLeave={() => setHover('')}>
        {Array.from({length: offset}, (_, i) => <span key={`empty-${i}`} />)}
        {Array.from({length: days}, (_, i) => {
          const value = iso(new Date(month.getFullYear(), month.getMonth(), i + 1, 12));
          const unavailable = !!(maxDate && value > maxDate) || !!(choosingEnd && maxDays && calendarDays(value, draftStart) > maxDays);
          const selected = value >= low && value <= high;
          const edge = value === low || value === high;
          return <button key={value} data-day type="button" disabled={unavailable} aria-label={label(value)} aria-pressed={selected} aria-current={value === iso(new Date()) ? 'date' : undefined}
            onClick={() => pick(value)} onMouseEnter={() => { if (choosingEnd && !unavailable) setHover(value); }}
            className={`h-10 text-sm disabled:opacity-30 disabled:cursor-not-allowed focus-visible:z-10 focus-visible:outline-forest ${selected ? edge ? 'rounded-lg bg-forest font-bold text-white' : 'bg-forest-lt text-forest' : 'rounded-lg text-ink hover:bg-cream'} ${value === iso(new Date()) && !selected ? 'font-bold underline underline-offset-4' : ''}`}>{i + 1}</button>;
        })}
      </div>
      {maxDate ? <p className="mt-3 text-xs text-muted">最遠可查看 {label(maxDate)}{!singleDate && maxDays ? `，每次最多 ${maxDays} 天` : ""}。</p> : null}
      {!singleDate ? <><p aria-live="polite" className="mt-3 text-xs text-muted">{choosingEnd ? '再選一天作為迄日，或直接套用單日。' : '點選起日，再點迄日。'}</p>
      <div className="mt-3 flex justify-end gap-2"><button type="button" onClick={() => { setOpen(false); trigger.current?.focus(); }} className="min-h-10 rounded-lg px-3 text-sm text-muted hover:bg-cream">取消</button><button type="button" disabled={!allowedTaskRange(draftStart, draftEnd, maxDate, maxDays)} onClick={() => apply()} className="min-h-10 rounded-lg bg-forest px-4 text-sm font-bold text-white">套用</button></div></> : null}
    </div> : null}
  </div>;
}
