'use client';

import { useDeleteConfirmation } from './useDeleteConfirmation';
import type { Task } from './taskStore';
import { occurrenceKey } from '@/lib/taskViewRules';
import { loadTaskPeriods, matchesTaskPeriods, loadStartedTaskIds } from '@/lib/taskSessionPeriod';
import { browserAuth } from '@/lib/supabase/browser';
import { useEffect, useState, useRef, useMemo } from 'react';
import { useSharedTasks } from './useSharedTasks';

type BookingChoice = { id: string; sessions: { title: string; room_kind: string; starts_at: string; ends_at: string } | null };
export type TaskSelection = ReturnType<typeof useTaskSelection>;
export function useTaskSelection(eligibleIds: number[], scope: string) {
  const deletion = useDeleteConfirmation();
  const deleteLock = useRef(false);
  const [tasks, setTasks, sync] = useSharedTasks();
  const [previews, registerPreviews] = useState<Task[]>([]);
  const allTasks = useMemo(() => [...tasks, ...previews.filter(preview => !tasks.some(task => occurrenceKey(task) === occurrenceKey(preview)))], [tasks, previews]);
  const availableIds = [...eligibleIds, ...allTasks.filter(task => task.id < 0).map(task => task.id)];
  const [selected, setSelected] = useState<number[]>([]);
  const [undoIds, setUndoIds] = useState<number[]>([]);
  const [pending, setPending] = useState(false);
  const dialog = useRef<HTMLDialogElement>(null);
  const [bookings, setBookings] = useState<BookingChoice[]>([]);
  const [choice, setChoice] = useState('');
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  useEffect(() => {
    if (!notice) return;
    const timer = window.setTimeout(() => setNotice(''), 4000);
    return () => window.clearTimeout(timer);
  }, [notice]);
  useEffect(() => { if (!undoIds.length) return; const timer = window.setTimeout(() => setUndoIds([]), 10000); return () => window.clearTimeout(timer); }, [undoIds]);
  async function openPicker() {
    setChoice(''); setError(''); setLoading(true); dialog.current?.showModal();
    try {
      const result = await browserAuth().from('bookings').select('id,sessions(title,starts_at,ends_at,room_kind)').eq('user_id', sync.userId!);
      if (result.error) throw result.error;
      const periods = await loadTaskPeriods(allTasks.filter(task => ids.includes(task.id)), sync.userId!);
      setBookings((result.data as unknown as BookingChoice[]).filter(b => b.sessions && new Date(b.sessions.starts_at).getTime() > Date.now() && matchesTaskPeriods(b.sessions.starts_at, periods)).sort((a,b) => a.sessions!.starts_at.localeCompare(b.sessions!.starts_at)));
    } catch { setError('無法載入場次，請關閉後重試。'); }
    finally { setLoading(false); }
  }
  async function resolveSelected(): Promise<number[]> {
    const client = browserAuth();
    const resolved: number[] = [];
    for (const id of ids) {
      if (id >= 0) { resolved.push(id); continue; }
      const task = allTasks.find(item => item.id === id);
      if (!task || !sync.userId) throw new Error('INVALID_TASKS');
      const random = new Uint32Array(2); crypto.getRandomValues(random);
      const saved = await client.from('tasks').upsert({ user_id: sync.userId,
        id: (random[0] & 0x1fffff) * 4294967296 + random[1], title: task.title, first_noticed: task.firstNoticed,
        deadline: task.deadline, recurring_goal_id: task.recurringGoalId, period_start: task.periodStart,
        period_end: task.periodEnd, occurrence_number: task.occurrenceNumber, completed: false, archived: false, priority: false
      }, { onConflict: 'user_id,recurring_goal_id,period_start,occurrence_number', ignoreDuplicates: true });
      if (saved.error) throw saved.error;
      const found = await client.from('tasks').select('id').eq('user_id', sync.userId).eq('recurring_goal_id', task.recurringGoalId!)
        .eq('period_start', task.periodStart!).eq('occurrence_number', task.occurrenceNumber!).single();
      if (found.error) throw found.error;
      resolved.push(Number(found.data.id));
    }
    setSelected(resolved);
    await sync.reload();
    return resolved;
  }
  async function goToSessions() {
    if (disabled) return;
    setPending(true); setError('');
    try { const resolved = await resolveSelected(); window.location.assign(`/sessions?tasks=${resolved.join(',')}`); }
    catch { setError('無法準備待辦，請重試。'); }
    finally { setPending(false); }
  }
  async function addToBooking() {
    if (disabled || !choice || !ids.length) return;
    setPending(true); setError('');
    try {
      const client = browserAuth();
      const periods = await loadTaskPeriods(allTasks.filter(task => ids.includes(task.id)), sync.userId!);
      const booking = bookings.find(item => item.id === choice);
      if (!booking?.sessions || !matchesTaskPeriods(booking.sessions.starts_at, periods)) throw new Error('TASK_OUTSIDE_PERIOD');
      const resolved = await resolveSelected();
      const existing = await client.from('booking_tasks').select('task_id').eq('booking_id', choice).eq('user_id', sync.userId!);
      if (existing.error) throw existing.error;
      const candidates = [...new Set([...(existing.data ?? []).map(item => Number(item.task_id)), ...resolved])];
      const available = await client.from('tasks').select('id').eq('user_id', sync.userId!).in('id', candidates).eq('completed', false).eq('archived', false);
      if (available.error) throw available.error;
      const valid = new Set((available.data ?? []).map(task => Number(task.id)));
      if (resolved.some(id => !valid.has(id))) {
        window.dispatchEvent(new Event('zashipao-cloud-tasks-updated'));
        throw new Error('INVALID_TASKS');
      }
      const combined = candidates.filter(id => valid.has(id));
      const result = await client.rpc('update_booking_tasks', { p_booking_id: choice, p_task_ids: combined });
      if (result.error) throw result.error;
      setNotice(`已將 ${ids.length} 項待辦加入這場`); setSelected([]); dialog.current?.close();
      window.dispatchEvent(new Event('zashipao-bookings-updated'));
    } catch (e) { setError((e as { message?: string }).message === 'TASK_OUTSIDE_PERIOD' ? '場次早於待辦開始日，請選擇當天或之後的場次。' : (e as { message?: string }).message === 'SESSION_STARTED' ? '這場已開始，請重新選擇場次。' : (e as { message?: string }).message === 'INVALID_TASKS' ? '選取的待辦狀態已變更，請關閉視窗後重新選取。' : '加入未確認成功，請重新載入後確認。'); }
    finally { setPending(false); }
  }
  useEffect(() => { setSelected([]); setUndoIds([]); }, [scope, sync.userId]);
  const ids = selected.filter(id => availableIds.includes(id) && allTasks.some(task => task.id === id && !task.completed && !task.archived));
  const [startedIds, setStartedIds] = useState<number[]>([]);
  const selectedKey = ids.join(',');
  useEffect(() => {
    let cancelled = false;
    setStartedIds([]);
    if (sync.userId && ids.length) void loadStartedTaskIds(tasks.filter(task => ids.includes(task.id)), sync.userId)
      .then(result => { if (!cancelled) setStartedIds(result); })
      .catch(() => { if (!cancelled) setError('無法確認待辦期間，請重新載入。'); });
    return () => { cancelled = true; };
  }, [selectedKey, sync.userId, tasks]);
  const actionableIds = ids.filter(id => startedIds.includes(id));
  const disabled = pending || sync.loading || sync.saving || !!sync.error;
  useEffect(() => {
    if (!ids.length || disabled) return;
    const hasOpenOverlay = () => !!document.querySelector('dialog[open], details[open], [role="dialog"]');
    const clearOutside = (event: PointerEvent) => {
      if (event.button !== 0 || hasOpenOverlay()) return;
      const target = event.target;
      if (!(target instanceof Element) || target.closest('[data-task-selection-area], button, a, input, select, textarea, label, summary, [role="button"], [contenteditable="true"]')) return;
      setSelected([]);
    };
    const clearWithEscape = (event: KeyboardEvent) => {
      if (event.key !== 'Escape' || event.defaultPrevented || hasOpenOverlay()) return;
      setSelected([]);
    };
    document.addEventListener('pointerdown', clearOutside);
    document.addEventListener('keydown', clearWithEscape);
    return () => {
      document.removeEventListener('pointerdown', clearOutside);
      document.removeEventListener('keydown', clearWithEscape);
    };
  }, [ids.length, disabled]);
  function toggle(id: number) {
    setSelected(current => current.includes(id) ? current.filter(value => value !== id) : [...current, id]);
  }
  async function complete(undo = false, singleId?: number) {
    if (disabled) return;
    let targets = undo ? undoIds : singleId !== undefined ? eligibleIds.filter(id => id === singleId) : ids;
    if (!targets.length) return;
    setPending(true);
    try {
      if (!undo) targets = await loadStartedTaskIds(tasks.filter(task => targets.includes(task.id)), sync.userId!);
      if (!targets.length) return;
      const saved = await setTasks(current => current.map(task => targets.includes(task.id) && !task.archived ? { ...task, completed: !undo } : task));
      if (!saved) return;
      if (undo) setUndoIds([]);
      else { setUndoIds(targets); setSelected(current => current.filter(id => !targets.includes(id))); setNotice(''); }
    } catch { setError('無法確認待辦期間，請重新載入後再試。'); } finally { setPending(false); }
  }
  const recurringIds = ids.filter(id => allTasks.some(task => task.id === id && (task.recurringGoalId || task.weeklyGoalId)));
  const onceIds = ids.filter(id => !recurringIds.includes(id));
  async function deleteSelected() {
    if (disabled || deleteLock.current) return;
    const targets = onceIds;
    if (!targets.length) return;
    deleteLock.current = true;
    try {
      const confirmed = await deletion.confirm(
        `確定刪除 ${targets.length} 項一次性待辦？也會從已安排的場次移除，但不會取消預約。此動作無法復原。`,
        { title: '刪除一次性待辦', confirm: '確認刪除' });
      if (!confirmed) return;
      setPending(true);
      const saved = await setTasks(current => current.filter(task => !targets.includes(task.id)));
      if (!saved) return;
      setSelected(current => current.filter(id => !targets.includes(id)));
      setNotice(`已刪除 ${targets.length} 項待辦`);
      window.dispatchEvent(new Event('zashipao-bookings-updated'));
    } catch { setError('無法確認待辦期間，請重新載入後再試。'); } finally { deleteLock.current = false; setPending(false); }
  }
  const toolbar = ids.length ? (
    <div className="flex flex-wrap items-center justify-center gap-2 text-center sm:gap-3">
      {actionableIds.length < ids.length ? <span className="w-full text-xs text-muted">尚未開始的待辦，開始後才能標記完成</span> : null}
      <span className="px-2 text-sm font-bold text-ink max-[480px]:w-full" role="status">已選 {ids.length} 項</span>
      <button type="button" disabled={disabled} onClick={() => void openPicker()} className="min-h-11 rounded-full bg-terracotta px-5 text-sm font-bold text-ink transition-colors hover:bg-terracotta/90 focus-visible:outline-forest disabled:opacity-50">選擇場次</button>
      <button type="button" disabled={disabled || actionableIds.length === 0} onClick={() => void complete()} className="min-h-11 rounded-full border border-forest/50 px-4 text-sm font-bold text-forest transition-colors hover:bg-forest-lt focus-visible:outline-forest disabled:cursor-not-allowed disabled:opacity-35">標記完成{actionableIds.length > 0 && actionableIds.length < ids.length ? `（${actionableIds.length}）` : ''}</button>
      {onceIds.length > 0 ? <button type="button" disabled={disabled} onClick={() => void deleteSelected()} className="min-h-11 rounded-full px-3 text-sm font-bold text-[#B43E2A] hover:bg-[#FCEBEB] focus-visible:outline-forest disabled:opacity-40">刪除{recurringIds.length ? `（${onceIds.length}）` : ''}</button> : null}
      <button type="button" disabled={disabled} onClick={() => setSelected([])} aria-label="取消全部選取" title="取消全部選取（Esc）" className="inline-flex size-11 shrink-0 items-center justify-center rounded-full text-xl text-muted transition-colors hover:bg-cream focus-visible:outline-forest disabled:opacity-40">×</button>
    </div>
  ) : undoIds.length ? (
    <div className="flex flex-wrap items-center justify-center gap-3 text-center text-sm text-forest">
      <span role="status">已標記 {undoIds.length} 項完成</span>
      <button type="button" disabled={disabled} onClick={() => void complete(true)} className="min-h-10 px-2 font-bold underline disabled:opacity-50">復原</button>
    </div>
  ) : null;
  const showBar = !!toolbar || !!notice;
  useEffect(() => {
    if (!showBar) return;
    const previous = document.body.style.paddingBottom;
    document.body.style.paddingBottom = 'calc(10rem + env(safe-area-inset-bottom))';
    return () => { document.body.style.paddingBottom = previous; };
  }, [showBar]);
  const actions = <>
    {deletion.dialog}
    {toolbar || notice ? <>
      <div className="pointer-events-none fixed inset-x-0 bottom-[max(1rem,env(safe-area-inset-bottom))] z-40 flex justify-center px-4">
        <div data-task-selection-area className="pointer-events-auto w-fit max-w-full rounded-3xl border border-border bg-paper p-3 shadow-[0_6px_28px_rgba(28,25,23,0.14)] sm:px-5">{toolbar}{ids.length > 0 && undoIds.length > 0 ? <div className="mt-2 flex items-center justify-center gap-2 text-sm text-forest"><span role="status">已標記 {undoIds.length} 項完成</span><button type="button" disabled={disabled} onClick={() => void complete(true)} className="min-h-10 px-2 underline disabled:opacity-50">復原</button></div> : null}{notice ? <div className="flex items-center justify-center gap-2"><p role="status" className="my-2 text-center text-sm text-forest">{notice}</p><button type="button" aria-label="關閉成功提示" onClick={() => setNotice('')} className="inline-flex size-11 items-center justify-center rounded-full text-muted hover:bg-cream focus-visible:outline-forest">×</button></div> : null}</div>
      </div>
    </> : null}
    <dialog ref={dialog} onCancel={event => { if (pending) event.preventDefault(); }} className="w-[calc(100%-2rem)] max-w-lg rounded-xl border border-border bg-paper p-5 text-ink shadow-xl backdrop:bg-black/35">
      <h2 className="text-xl font-bold">加入哪一場？</h2>
      <p className="mt-2 text-sm text-muted">已選 {ids.length} 項待辦 · 尚未開始的預約</p>
      {loading ? <p role="status" className="my-4">載入中…</p> : !error && !bookings.length ? <div className="my-5"><p className="mb-3">{recurringIds.length ? '目前沒有可加入的已預約場次。過期待辦可以安排到之後的場次補做；場次不能早於所選待辦的開始日。' : '目前沒有可加入的預約。'}</p><button type="button" disabled={disabled} className="min-h-11 font-bold text-forest underline disabled:opacity-40" onClick={() => void goToSessions()}>去預約場次 →</button></div> : null}
      <div className="my-4 max-h-72 space-y-2 overflow-auto">{!loading && bookings.map(booking => <label key={booking.id} className="flex cursor-pointer items-center gap-3 rounded-lg border border-border p-3">
        <input type="radio" name="batch-booking" value={booking.id} checked={choice === booking.id} disabled={pending} onChange={() => setChoice(booking.id)} className="accent-forest" />
        <span><span className="flex flex-wrap items-center gap-2"><strong>{booking.sessions?.title}</strong><span className="rounded bg-forest-lt px-2 py-0.5 text-xs font-semibold text-forest">{booking.sessions?.room_kind === 'hosted' ? '主持房' : '安靜房'}</span></span><span className="block text-sm text-muted">{new Date(booking.sessions!.starts_at).toLocaleString('zh-TW')}</span></span>
      </label>)}</div>
      {error ? <p role="alert" className="my-3 text-sm text-terracotta">{error}</p> : null}
      <div className="flex justify-end gap-2"><button type="button" disabled={pending} onClick={() => dialog.current?.close()} className="min-h-11 rounded-lg border border-border px-4">取消</button>{bookings.length > 0 ? <button type="button" disabled={disabled || loading || !choice || !ids.length} onClick={() => void addToBooking()} className="min-h-11 rounded-lg bg-forest px-4 font-bold text-white disabled:opacity-40">{pending ? '加入中…' : `加入這場（${ids.length} 項）`}</button> : null}</div>
    </dialog>
  </>;
  function toggleAll(targets: number[]) {
    const available = targets.filter(id => availableIds.includes(id));
    const all = available.length > 0 && available.every(id => ids.includes(id));
    setSelected(current => all ? current.filter(id => !available.includes(id)) : [...new Set([...current, ...available])]);
  }
  return { ids, registerPreviews, clear: () => setSelected([]), toggle, toggleAll, completeOne: (id: number) => complete(false, id), disabled, actions };
}

export function TaskSelectAll({ selection, taskIds, label, onSelectAll }: { selection: TaskSelection; taskIds: number[]; label: string; onSelectAll?: (ids: number[]) => void }) {
  const count = taskIds.filter(id => selection.ids.includes(id)).length;
  const all = taskIds.length > 0 && count === taskIds.length;
  return <button type="button" disabled={selection.disabled || taskIds.length === 0} aria-label={label} aria-pressed={all}
    onClick={() => { selection.toggleAll(taskIds); if (!all) onSelectAll?.(taskIds); }}
    className="min-h-9 rounded-md border border-forest/35 bg-white px-3 text-xs font-bold text-forest transition-colors hover:border-forest hover:bg-paper disabled:opacity-40">
    {all ? '取消全選' : count > 0 ? `全選（已選 ${count}）` : '全選'}
  </button>;
}

export function TaskSelectionControls({ selection, taskIds, label, active, onActiveChange, onSelectAll }: {
  selection: TaskSelection;
  taskIds: number[];
  label: string;
  active: boolean;
  onActiveChange: (active: boolean) => void;
  onSelectAll?: (ids: number[]) => void;
}) {
  if (!active) return <button type="button" disabled={selection.disabled || taskIds.length === 0}
    onClick={() => onActiveChange(true)} className="inline-flex min-h-10 items-center gap-2 rounded-full border border-forest/35 bg-white px-4 text-xs font-bold text-forest shadow-sm transition-colors hover:border-forest hover:bg-forest-lt disabled:opacity-40">
    <svg className="size-4" viewBox="0 0 20 20" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><circle cx="6" cy="6" r="3"/><path d="m4.8 6 1 1 1.8-2M11 5h5M11 10h5M4 14h12"/></svg>
    選取多項
  </button>;
  return <div className="inline-flex flex-wrap items-center justify-end gap-2 rounded-lg bg-forest-lt/70 px-2 py-1.5">
    <span className="px-1 text-xs font-bold text-forest">正在選取</span>
    <TaskSelectAll selection={selection} taskIds={taskIds} label={label} onSelectAll={onSelectAll} />
    <button type="button" onClick={() => { selection.clear(); onActiveChange(false); }} className="min-h-9 rounded-md px-3 text-xs font-bold text-muted hover:bg-white/80">
      結束
    </button>
  </div>;
}
