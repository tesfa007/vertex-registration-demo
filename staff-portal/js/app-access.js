// Customer details > Mobile app: give a one-time code, see who is connected, disconnect. Load after messaging.js.
(function () {
  'use strict';
  const K = window.vxKit;
  if (!K) return;
  const { esc, say, rpc, dialog, when } = K;
  const shell = html => dialog('Mobile app', `<div class="as-form"><div class="full">${html}</div></div>`);

  async function code(id, name) {
    try {
      const r = await rpc('create_member_link_code', { p_member: id });
      shell(`<p>Give this code to <b>${esc(name)}</b>, only after you checked their ID.</p>
        <p style="font:700 30px/1.4 'Space Grotesk',monospace;letter-spacing:.08em;text-align:center;margin:14px 0" data-code>${esc(r.code)}</p>
        <p class="as-sub">It works once, until ${esc(when(r.expires_at))}. It is not shown again. In the mobile app the customer presses Log In, then Use a branch code, creates a sign-in with a PIN and types the code.</p>`);
    } catch (x) { say(x.message, true); }
  }
  async function pinCode(id, name) {
    try {
      const r = await rpc('create_member_pin_code', { p_member: id });
      shell(`<p>Give this code to <b>${esc(name)}</b>, only after you checked their ID.</p>
        <p style="font:700 30px/1.4 'Space Grotesk',monospace;letter-spacing:.08em;text-align:center;margin:14px 0" data-code>${esc(r.code)}</p>
        <p class="as-sub">It works once, until ${esc(when(r.expires_at))}. It is not shown again. In the mobile app the customer presses Forgot PIN, then Code from my branch, and chooses a new PIN. Never ask the customer for the PIN itself.</p>`);
    } catch (x) { say(x.message, true); }
  }
  window.vxAppAccess = async id => {
    let s;
    try { s = await rpc('member_app_status', { p_member: id }); } catch (x) { return say(x.message, true); }
    if (s.linked) { const d = dialog('Mobile app', `<div class="as-form"><p class="full"><b>${esc(s.name)}</b> uses the mobile app with the sign-in <b>${esc(s.email || 'unknown')}</b>.</p>
      <div class="full"><button type="button" class="as-btn alt" data-pin>Code for a new PIN</button><p class="as-sub" style="margin:6px 0 0">For a customer who forgot the PIN. The old PIN works until the new one is chosen.</p></div>
      <label class="full">Reason to disconnect<input class="pay-input" name="reason" required minlength="3" maxlength="300"><small>The sign-in stops seeing this customer's accounts at once. You can give a new code afterwards.</small></label></div>`,
      { save: 'Disconnect', onSave: async (f, d) => { await rpc('disconnect_member', { p_member: id, p_reason: d.get('reason') }); say('Mobile app disconnected'); } }); d.querySelector('[data-pin]').onclick = () => { d.close(); pinCode(id, s.name); }; return d; }
    dialog('Mobile app', `<div class="as-form"><p class="full"><b>${esc(s.name)}</b> (${esc(s.number)}) does not use the mobile app yet.</p>
      ${s.code_until ? `<p class="full as-sub">A code was already given and works until ${esc(when(s.code_until))}. A new code replaces it.</p>` : ''}</div>`,
      { save: s.code_until ? 'Create a new code' : 'Create a code', onSave: async () => { setTimeout(() => code(id, s.name)); } });
  };
})();
