"use client";

import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { useState } from "react";
import { authRedirect } from "@/lib/authRedirect";
import { browserAuth } from "@/lib/supabase/browser";
import { Logo } from "./Logo";

export function AuthConsent() {
  const router = useRouter();
  const searchParams = useSearchParams();
  const [accepted, setAccepted] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  async function confirm() {
    if (!accepted || busy) return;
    setBusy(true);
    setMessage("");
    const { error } = await browserAuth().auth.updateUser({
      data: { age_confirmed: true, terms_accepted_at: new Date().toISOString() }
    });
    if (error) {
      setMessage("目前無法儲存確認，請稍後再試。");
      setBusy(false);
      return;
    }
    router.replace(authRedirect(searchParams.get("next")));
    router.refresh();
  }

  return (
    <main className="min-h-screen bg-paper px-[6%] py-8">
      <div className="mx-auto max-w-6xl"><Logo /></div>
      <section className="mx-auto mt-20 w-full max-w-[460px] rounded-lg border border-border bg-paper p-8 shadow-lift max-[520px]:p-6">
        <div className="mb-2 text-xs font-bold uppercase tracking-[.1em] text-terracotta">最後一步</div>
        <h1 className="mb-3 text-3xl font-black tracking-normal">確認使用資格</h1>
        <p className="mb-6 text-sm leading-[1.7] text-muted">確認後，就會帶你回到剛才的頁面。</p>
        <label className="flex items-start gap-3 rounded-lg border border-border bg-cream px-4 py-3 text-sm leading-6 text-muted">
          <input
            type="checkbox"
            checked={accepted}
            onChange={event => setAccepted(event.target.checked)}
            className="mt-1 size-4 shrink-0 accent-forest"
          />
          <span>
            我確認已年滿 18 歲，並同意{' '}
            <Link href="/terms" className="font-bold text-forest underline underline-offset-2">使用條款</Link>
            {' '}與{' '}
            <Link href="/privacy" className="font-bold text-forest underline underline-offset-2">隱私政策</Link>。
          </span>
        </label>
        <button
          type="button"
          disabled={!accepted || busy}
          onClick={() => void confirm()}
          className="mt-5 w-full rounded-lg bg-terracotta px-5 py-3 text-base font-bold text-ink transition-colors hover:bg-terracotta-d disabled:cursor-not-allowed disabled:opacity-50"
        >
          {busy ? "儲存中…" : "確認並繼續"}
        </button>
        {message ? <div role="alert" className="mt-5 rounded-xl bg-terracotta-lt p-4 text-sm text-terracotta">{message}</div> : null}
      </section>
    </main>
  );
}
