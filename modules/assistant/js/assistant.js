let currentRole = 'customer';

  function setRole(role, btn) {
    currentRole = role;
    document.querySelectorAll('.role-btn').forEach(b => b.classList.remove('active'));
    if (btn) btn.classList.add('active');
    const roleLabel = role === 'officer' ? 'Desk Officer (Branch CBS)' : 'Customer (Mobile App)';
    appendBot(`Switched guide mode to <b>${roleLabel}</b>. Ask me where any function is located!`);
  }

  function askBot(text) {
    document.getElementById('chatInput').value = text;
    sendUserMsg();
  }

  function esc(s) {
    return String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  }

  function appendBot(html) {
    const thread = document.getElementById('chatThread');
    const div = document.createElement('div');
    div.className = 'msg bot';
    div.innerHTML = `<div class="bubble">${html}</div><span class="msg-time">Just now</span>`;
    thread.appendChild(div);
    thread.scrollTop = thread.scrollHeight;
  }

  function sendUserMsg() {
    const input = document.getElementById('chatInput');
    const q = input.value.trim();
    if (!q) return;

    const thread = document.getElementById('chatThread');
    const uDiv = document.createElement('div');
    uDiv.className = 'msg user';
    uDiv.innerHTML = `<div class="bubble">${esc(q)}</div><span class="msg-time">Just now</span>`;
    thread.appendChild(uDiv);
    input.value = '';
    thread.scrollTop = thread.scrollHeight;

    setTimeout(() => {
      const lq = q.toLowerCase();
      let html = '';

      if (lq.includes('work') || lq.includes('overview') || lq.includes('system')) {
        html = `<b>How Vertex SACCO Works:</b><br>1. <b>Customer Mobile App</b> (<code>customer-registration.html</code>): Members self-register using Fayda ID or Phone OTP, choose Shares &amp; Savings, pay via Telebirr/CBE Birr/Chapa, sign, and receive a Digital Passbook.<br>2. <b>Branch Staff CBS</b> (<code>member-registration.html</code>): Desk Officers sign in to view visual analytics, onboard walk-in members, and manage Finance, Loans, Auditing, and Settings.`;
      } else if (lq.includes('register') || lq.includes('onboard') || lq.includes('sign up')) {
        if (currentRole === 'officer') {
          html = `<b>Desk Officer Member Registration:</b><br>Open the Staff CBS Portal, sign in, and click <b>Registration</b> in the left sidebar (or <b>+ New Member Registration</b> on the Dashboard).<div class="loc-tag">Location: member-registration.html → Sidebar → Registration</div><br><a class="go-link" href="member-registration.html">Open Staff CBS →</a>`;
        } else {
          html = `<b>Customer Self-Registration:</b><br>Tap <b>Get Started</b> on the mobile hero screen, verify via Fayda ID or Phone OTP, fill Personal &amp; Address details, select Shares &amp; Savings, complete the <b>Payment Gateway</b>, and sign to activate.<div class="loc-tag">Location: customer-registration.html → Get Started</div><br><a class="go-link" href="customer-registration.html">Open Mobile App →</a>`;
        }
      } else if (lq.includes('payment') || lq.includes('telebirr') || lq.includes('cbe') || lq.includes('chapa') || lq.includes('gateway')) {
        html = `<b>Payment Gateways (Telebirr, CBE Birr, AwashBirr, Amole, Chapa):</b><br>• <b>During Registration:</b> Appears right after <i>Shares &amp; Savings</i> before account activation.<br>• <b>After Login:</b> Available in <i>Deposit</i>, <i>Instant Credit</i>, and <i>Savings Plans</i>.<div class="loc-tag">Location: customer-registration.html → Payment Gateway / Deposit</div><br><a class="go-link" href="customer-registration.html">Go to Mobile App →</a>`;
      } else if (lq.includes('coa') || lq.includes('product') || lq.includes('setting') || lq.includes('finance') || lq.includes('audit') || lq.includes('report') || lq.includes('staff') || lq.includes('cbs')) {
        html = `<b>Branch Staff CBS Modules:</b><br>All modules are in the <b>left sidebar</b> of the Staff Portal:<br>• <b>Dashboard</b> (Visual charts &amp; live status)<br>• <b>Registration</b> (5-step onboarding)<br>• <b>Setting &amp; Configuration</b> (COA &amp; Products)<br>• <b>Finance</b> (Ledger &amp; Payments)<br>• <b>Loan, Auditing, Reports, Admin, Search</b><div class="loc-tag">Location: member-registration.html → Left Sidebar</div><br><a class="go-link" href="member-registration.html">Open Staff CBS →</a>`;
      } else if (lq.includes('loan') || lq.includes('credit')) {
        html = `<b>Loans &amp; Instant Credit:</b><br>• <b>Customers:</b> Tap <i>Instant Credit</i> or <i>Loans</i> on the Mobile Dashboard.<br>• <b>Desk Officers:</b> Use the <b>Loan</b> module in the Staff CBS left sidebar.<div class="loc-tag">Location: Mobile Dashboard → Loans / Instant Credit</div>`;
      } else if (lq.includes('fayda') || lq.includes('kyc') || lq.includes('otp')) {
        html = `<b>Fayda National ID e-KYC:</b><br>In Step 1 of registration (both Mobile &amp; Staff CBS), choose <b>Fayda National ID</b>, enter the 16-digit FAN, and verify with the 6-digit OTP to auto-fill legal name, gender, and DOB.`;
      } else {
        html = `I can help you locate any feature! Try asking about <b>registration</b>, <b>payment gateway (Telebirr/CBE)</b>, <b>Staff CBS modules (COA, Finance, Reports)</b>, <b>loans</b>, or <b>how the system works</b>. You can also submit a request on the right.`;
      }
      appendBot(html);
    }, 250);
  }

  function submitSupportRequest() {
    const role = document.getElementById('reqRole').value;
    const topic = document.getElementById('reqTopic').value;
    const contact = document.getElementById('reqContact').value.trim();
    const box = document.getElementById('reqStatusBox');
    const ref = 'REQ-2026-' + Math.floor(1000 + Math.random() * 9000);
    box.style.display = 'block';
    box.innerHTML = `✓ Request submitted! Reference: <b>${ref}</b><br>Role: ${esc(role)} · Topic: ${esc(topic)} · Contact: ${esc(contact)}`;
    document.getElementById('reqDetails').value = '';
  }
