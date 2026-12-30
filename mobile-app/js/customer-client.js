// The customer app's own connection and sign-in. It uses the same database as the staff portal, and nothing else from it.
(function () {
  'use strict';
  if (!window.supabase?.createClient) { console.warn('[Vertex app] Supabase JS v2 library not loaded.'); return; }

  // The publishable key is made for browsers; the access rules in the database protect the data.
  const SUPABASE_URL = 'https://hhjtpxhvcynphahckyas.supabase.co';
  const SUPABASE_KEY = 'sb_publishable_TNifJk983HQ-p4hVn057vQ_xsBUdb-7';

  // What an email link says. Read here because the library clears it from the address.
  const link = new URLSearchParams(location.hash.slice(1));
  window.vertexAuthLink = { type: link.get('type'), error: link.get('error_code') || link.get('error') };

  // The sign-in lasts until the tab is closed. A staff sign-in in the same browser is not touched.
  const sb = window.vertexSupabase = window.supabase.createClient(SUPABASE_URL, SUPABASE_KEY, {
    auth: { storage: window.sessionStorage, storageKey: 'vx-customer-auth' },
    global: { headers: { 'X-Client-Info': 'vertex-app' } }
  });
  window.vxRobotCheck?.guard(sb);

  // 'local' ends only this sign-in, not other devices.
  window.vertexCustomerAuth = {
    signUp: (email, password, fullName) =>
      sb.auth.signUp({ email, password, options: { data: { full_name: fullName }, emailRedirectTo: location.origin + location.pathname } }),
    async signIn(email, password) {
      const res = await sb.auth.signInWithPassword({ email, password });
      if (res.error || !res.data?.user) return res;
      const { data: profile, error } = await sb.from('profiles').select('role, account_status').eq('id', res.data.user.id).maybeSingle();
      const refuse = error || (!profile ? new Error('This sign-in is not complete. Please contact your branch.')
        : profile.account_status !== 'active' ? new Error('This sign-in is switched off. Please contact your branch.')
        : profile.role !== 'customer' ? new Error('This is a staff account. Please use the staff portal.') : null);
      if (refuse) { await sb.auth.signOut({ scope: 'local' }); return { data: null, error: refuse }; }
      return { data: { user: res.data.user, profile }, error: null };
    },
    signOut: () => sb.auth.signOut({ scope: 'local' })
  };
})();
