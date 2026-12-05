'use client';
import Link from 'next/link';
import { useEffect, useRef, useState } from 'react';
import { browserAuth } from '@/lib/supabase/browser';
export function HostingEntry() {
  const [state, setState] = useState<{eligible:boolean; count:number; pending:number} | 'loading' | 'guest' | 'error'>('loading');
  const [noticeUserId, setNoticeUserId] = useState<string | null>(null);
  const notice = useRef<HTMLDialogElement>(null);
  const dismissNotice = () => {
    if (noticeUserId) {
      try { localStorage.setItem(`hosting-unlock-seen:${noticeUserId}`, '1'); } catch { /* The notice can still be dismissed for this visit. */ }
    }
    notice.current?.close();
    setNoticeUserId(null);
  };
  useEffect(() => {
    let active = true, generation = 0;
    const load = async () => {
      const token = ++generation;
      setState('loading');
      try {
        const db = browserAuth();
        const {data:{user},error} = await db.auth.getUser();
        if (!active || token !== generation) return;
        if (!user) { setState('guest'); return; }
        if (error) throw error;
        const result = await db.rpc('get_hosting_status');
        if (!active || token !== generation) return;
        if (result.error || typeof result.data?.eligible !== 'boolean' || !Number.isInteger(result.data?.qualifying_sessions)) throw new Error('Unavailable');
        setState({eligible:result.data.eligible,count:Math.max(0,Math.min(5,result.data.qualifying_sessions)),pending:result.data.pending_sessions ?? 0});
        if (result.data.eligible) {
          let seen = false;
          try { seen = localStorage.getItem(`hosting-unlock-seen:${user.id}`) === '1'; } catch { /* Show the notice when storage is unavailable. */ }
          if (!seen) setNoticeUserId(user.id);
        }
      } catch { if (active && token === generation) setState('error'); }
    };
    void load();
    const {data:{subscription}} = browserAuth().auth.onAuthStateChange(event => {
      if (event === 'INITIAL_SESSION') return;
      ++generation; setState('loading');
      // Auth callbacks must finish before another auth request begins.
      window.setTimeout(() => { if (active) void load(); },0);
    });
    window.addEventListener('focus',load);
    return () => { active=false; ++generation; subscription.unsubscribe(); window.removeEventListener('focus',load); };
  },[]);
  useEffect(() => {
    if (noticeUserId && !notice.current?.open) notice.current?.showModal();
  }, [noticeUserId]);
  if (typeof state === 'object') return <>
    <Link href="/sessions/new" className={`inline-flex min-h-11 items-center rounded-lg px-4 py-2 text-sm ${state.eligible ? 'border border-forest font-bold text-forest' : 'text-muted underline'}`}>{state.eligible ? '＋ 開房間' : state.count >= 5 ? '正在確認開房資格' : `再完成 ${5-state.count} 場即可開房`}</Link>
    <dialog ref={notice} aria-labelledby="hosting-unlock-title" onCancel={event => { event.preventDefault(); dismissNotice(); }} className="m-auto w-[calc(100%-2rem)] max-w-md rounded-lg border border-border bg-paper p-6 text-ink shadow-xl backdrop:bg-black/40">
      <h2 id="hosting-unlock-title" className="text-2xl font-bold">你已取得開房資格</h2>
      <p className="mt-4 text-sm leading-7 text-muted">你已完成 5 場至少 40 分鐘的共做。現在可以建立自己的雜事房了。</p>
      <div className="mt-6 flex flex-wrap justify-end gap-3">
        <button type="button" className="min-h-11 rounded-lg border border-border px-4 py-2 text-sm font-bold" onClick={dismissNotice}>稍後再說</button>
        <Link href="/sessions/new" className="inline-flex min-h-11 items-center rounded-lg bg-forest px-5 py-2 text-sm font-bold text-white" onClick={dismissNotice}>開一場雜事房</Link>
      </div>
    </dialog>
  </>;
  if (state === 'guest') return <Link href="/login" className="text-sm text-muted underline">登入查看開房資格</Link>;
  return <span role="status" className="text-sm text-muted">{state === 'loading' ? '正在確認開房資格…' : '開房資格暫時無法載入'}</span>;
}
