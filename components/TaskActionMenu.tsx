'use client';

import { useEffect, useRef, type ReactNode } from 'react';

export function TaskActionMenu({ label, children }: { label: string; children: ReactNode }) {
  const root = useRef<HTMLDetailsElement>(null);
  useEffect(() => {
    const closeOutside = (event: Event) => {
      const menu = root.current;
      if (menu?.open && !menu.contains(event.target as Node)) menu.open = false;
    };
    const escape = (event: KeyboardEvent) => {
      const menu = root.current;
      if (event.key !== 'Escape' || !menu?.open) return;
      menu.open = false;
      menu.querySelector('summary')?.focus();
    };
    document.addEventListener('pointerdown', closeOutside);
    document.addEventListener('focusin', closeOutside);
    document.addEventListener('keydown', escape);
    return () => {
      document.removeEventListener('pointerdown', closeOutside);
      document.removeEventListener('focusin', closeOutside);
      document.removeEventListener('keydown', escape);
    };
  }, []);
  return <details ref={root} className="relative">
    <summary aria-label={label} className="flex size-11 cursor-pointer list-none items-center justify-center rounded-lg text-xl hover:bg-cream focus-visible:outline-forest">⋯</summary>
    <div className="absolute right-0 z-20 grid w-44 rounded-lg border border-border bg-paper p-1 text-sm shadow-lift" onClick={event => {
      if ((event.target as Element).closest('button:not(:disabled)') && root.current) root.current.open = false;
    }}>{children}</div>
  </details>;
}
