// "I am not a robot": every sign-in, registration and password email carries a proof from Cloudflare Turnstile. Supabase checks it.
// SITE_KEY is public. While it is empty, nothing is loaded and nothing changes.
// Order when switching on: 1. put the site key here and publish, 2. then turn on Captcha protection in Supabase with the secret key.
// To switch off: first in Supabase, then empty the key here.
(function () {
  'use strict';
  const SITE_KEY = '';
  const SRC = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
  const NO = 'The safety check did not finish. Check your internet, reload the page and try again.';
  let ready = null;

  const load = () => ready ||= new Promise((ok, no) => {
    const s = document.createElement('script');
    s.src = SRC; s.async = true;
    s.onload = () => window.turnstile ? ok(window.turnstile) : no(new Error(NO));
    s.onerror = () => { s.remove(); ready = null; no(new Error(NO)); };
    document.head.appendChild(s);
  });

  // One proof works once, so each request asks for a new one. People see something only when Cloudflare is not sure.
  async function proof() {
    const t = await load(), box = document.createElement('div');
    box.setAttribute('role', 'dialog'); box.setAttribute('aria-label', 'Safety check');
    box.style.cssText = 'position:fixed;left:50%;bottom:24px;transform:translateX(-50%);z-index:2147483647;max-width:calc(100vw - 16px)';
    document.body.appendChild(box);
    let id, clock;
    try {
      return await new Promise((ok, no) => {
        const fail = () => no(new Error(NO));
        clock = setTimeout(fail, 90000);
        id = t.render(box, { sitekey: SITE_KEY, appearance: 'interaction-only', callback: ok, 'error-callback': () => { fail(); return true; }, 'timeout-callback': fail, 'unsupported-callback': fail });
      });
    } finally { clearTimeout(clock); try { t.remove(id); } catch (_) { } box.remove(); }
  }

  function guard(client) {
    if (!SITE_KEY || !client?.auth) return client;
    const a = client.auth, failed = e => ({ data: { user: null, session: null }, error: Object.assign(new Error(e.message || NO), { code: 'robot_check' }) });
    ['signUp', 'signInWithPassword', 'signInWithOtp', 'resend'].forEach(k => {
      const real = a[k].bind(a);
      a[k] = async arg => { let captchaToken; try { captchaToken = await proof(); } catch (e) { return failed(e); } return real({ ...arg, options: { ...arg.options, captchaToken } }); };
    });
    const reset = a.resetPasswordForEmail.bind(a);
    a.resetPasswordForEmail = async (email, o) => { let captchaToken; try { captchaToken = await proof(); } catch (e) { return failed(e); } return reset(email, { ...o, captchaToken }); };
    // Loaded while the person types, so signing in is not slower.
    addEventListener('focusin', () => load().catch(() => { }), { once: true });
    return client;
  }
  window.vxRobotCheck = { guard, on: !!SITE_KEY };
})();
