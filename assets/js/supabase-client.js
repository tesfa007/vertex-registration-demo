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

  window.vertexSupabase = window.supabase.createClient(SUPABASE_URL, SUPABASE_KEY);
})();

