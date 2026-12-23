// Shared Supabase client for Vertex-CBS (Stage 1)
(function () {
  'use strict';
  if (window.vertexSupabase) return;
  if (!window.supabase || typeof window.supabase.createClient !== 'function') {
    console.warn('[Vertex-CBS] Supabase JS v2 library not loaded.');
    return;
  }

  const SUPABASE_URL = 'https://hhjtpxhvcynphahckyas.supabase.co';
  const SUPABASE_KEY = 'sb_publishable_TNifJk983HQ-p4hVn057vQ_xsBUdb-7';

  // A random id for this browser, used by Admin > Device Access. It travels in the client-info
  // header because every Supabase service already accepts that header.
  let deviceId = null;
  try {
    deviceId = localStorage.getItem('vx-device-id');
    if (!deviceId) { deviceId = crypto.randomUUID(); localStorage.setItem('vx-device-id', deviceId); }
  } catch (_) { }

  // The customer app keeps its own sign-in, only until the tab is closed. A staff sign-in in the same browser is not touched.
  const customerApp = location.pathname.includes('/mobile-setup/');
  if (customerApp) {
    // What an email link says. Read here because the library clears it from the address.
    const link = new URLSearchParams(location.hash.slice(1));
    window.vertexAuthLink = { type: link.get('type'), error: link.get('error_code') || link.get('error') };
  }

  window.vertexSupabase = window.supabase.createClient(SUPABASE_URL, SUPABASE_KEY, {
    ...(customerApp ? { auth: { storage: window.sessionStorage, storageKey: 'vx-customer-auth' } } : {}),
    global: { headers: { 'X-Client-Info': 'vertex-portal' + (deviceId ? '; device=' + deviceId : '') } }
  });
})();

