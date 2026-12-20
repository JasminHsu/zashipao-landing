import { createServerClient } from '@supabase/ssr';
import { NextRequest, NextResponse } from 'next/server';
import { authRedirect } from '@/lib/authRedirect';
export async function GET(request: NextRequest) {
  const origin = process.env.NEXT_PUBLIC_SITE_URL ?? request.nextUrl.origin;
  const code = request.nextUrl.searchParams.get('code');
  const next = request.nextUrl.searchParams.get('next');
  const provider = request.nextUrl.searchParams.get('provider');
  const response = NextResponse.redirect(new URL(authRedirect(next), origin));
  response.headers.set('Cache-Control', 'private, no-store');
  if (code && !request.nextUrl.searchParams.has('error')) {
    try {
      const supabase = createServerClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!, {
        cookies: {
          getAll: () => request.cookies.getAll(),
          setAll: values => values.forEach(({ name, value, options }) => response.cookies.set(name, value, options))
        }
      });
      const { error } = await supabase.auth.exchangeCodeForSession(code);
      if (!error) {
        if (provider === 'google') {
          const { data: { user } } = await supabase.auth.getUser();
          const hasAcceptedTerms = user?.user_metadata?.age_confirmed === true && Boolean(user.user_metadata?.terms_accepted_at);
          const acceptedBeforeOAuth = request.cookies.get('zashipao_oauth_terms')?.value === 'accepted';
          response.cookies.set('zashipao_oauth_terms', '', { path: '/', maxAge: 0 });

          if (!hasAcceptedTerms && acceptedBeforeOAuth) {
            const { error: updateError } = await supabase.auth.updateUser({
              data: { age_confirmed: true, terms_accepted_at: new Date().toISOString() }
            });
            if (updateError) throw updateError;
          } else if (!hasAcceptedTerms) {
            const consent = NextResponse.redirect(new URL(`/auth/consent?next=${encodeURIComponent(authRedirect(next))}`, origin));
            response.cookies.getAll().forEach(cookie => consent.cookies.set(cookie));
            consent.headers.set('Cache-Control', 'private, no-store');
            return consent;
          }
        }
        return response;
      }
    } catch {
      // Network or provider failures should return to recovery, not an error page.
    }
  }
  const failed = NextResponse.redirect(new URL(next === '/reset-password' ? '/forgot-password?error=confirmation' : '/login?error=confirmation', origin));
  failed.headers.set('Cache-Control', 'private, no-store');
  response.cookies.getAll().forEach(cookie => failed.cookies.set(cookie));
  return failed;
}
