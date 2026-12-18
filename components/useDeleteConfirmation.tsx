'use client';

import { useEffect, useId, useRef, useState } from 'react';

export function useDeleteConfirmation() {
  const ref = useRef<HTMLDialogElement>(null);
  const resolve = useRef<((confirmed: boolean) => void) | null>(null);
  const [labels, setLabels] = useState({ title: '刪除待辦', confirm: '確認刪除' });
  const [message, setMessage] = useState('');
  const titleId = useId();
  useEffect(() => () => { resolve.current?.(false); }, []);
  function finish(confirmed: boolean) {
    ref.current?.close();
    resolve.current?.(confirmed);
    resolve.current = null;
  }
  function confirm(message: string, options = { title: '刪除待辦', confirm: '確認刪除' }): Promise<boolean> {
    resolve.current?.(false);
    setMessage(message); setLabels(options);
    ref.current?.showModal();
    return new Promise(result => { resolve.current = result; });
  }
  const dialog = <dialog ref={ref} aria-labelledby={titleId} onCancel={event => { event.preventDefault(); finish(false); }} className="w-[calc(100%-2rem)] max-w-md rounded-xl border border-border bg-paper p-6 text-ink shadow-xl backdrop:bg-black/35">
    <h2 id={titleId} className="text-xl font-bold">{labels.title}</h2>
    <p className="mt-3 whitespace-pre-line text-sm leading-relaxed text-muted">{message}</p>
    <div className="mt-6 flex justify-end gap-3">
      <button type="button" autoFocus onClick={() => finish(false)} className="min-h-11 rounded-lg border border-border px-4 font-bold text-muted">保留待辦</button>
      <button type="button" onClick={() => finish(true)} className="min-h-11 rounded-lg bg-[#B43E2A] px-4 font-bold text-white hover:bg-[#963322]">{labels.confirm}</button>
    </div>
  </dialog>;
  return { confirm, dialog };
}
