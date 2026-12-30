// Supabase client of the staff portal. The customer app has its own in mobile-app/js/customer-client.js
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

  window.vertexSupabase = window.supabase.createClient(SUPABASE_URL, SUPABASE_KEY, {
    global: { headers: { 'X-Client-Info': 'vertex-portal' + (deviceId ? '; device=' + deviceId : '') } }
  });
  window.vxRobotCheck?.guard(window.vertexSupabase);
})();

