// Financial Modules Supabase Sync (Accounts, Shares, Transactions, Loans)
(function () {
  'use strict';

  async function syncStaffFinancialData() {
    const sb = window.vertexSupabase;
    if (!sb || !window.vertexAuthProfile) return;

    // 1. Sync Accounts
    if (typeof CBS_ACCOUNTS_DATA !== 'undefined') {
      const { data: accs, error: accErr } = await sb
        .from('accounts')
        .select('id, member_id, account_number, category, account_type, balance, reserved_fund, interest_rate, status, members(full_name, member_number, phone), branches(name)')
        .order('created_at', { ascending: false });
      if (!accErr && Array.isArray(accs) && accs.length) {
        accs.forEach(a => {
          if (!CBS_ACCOUNTS_DATA.some(x => x.accNo === a.account_number || x._dbId === a.id)) {
            CBS_ACCOUNTS_DATA.unshift({
              _dbId: a.id,
              name: a.members?.full_name || 'Member',
              custNo: a.members?.member_number || a.member_id.slice(0, 8).toUpperCase(),
              cat: a.category,
              accNo: a.account_number,
              type: a.account_type,
              office: a.branches?.name || 'Bole Main',
              credits: Number(a.balance || 0).toLocaleString('en-US'),
              debits: '0',
              reserved: Number(a.reserved_fund || 0).toLocaleString('en-US'),
              balance: Number(a.balance || 0).toLocaleString('en-US'),
              interest: (a.interest_rate || 8.5) + '%',
              status: a.status,
              phone: a.members?.phone || ''
            });
          }
        });
        if (typeof window.renderAccountsTable === 'function') window.renderAccountsTable();
      }
    }

    // 2. Sync Shares
    if (typeof CBS_SHARES_DATA !== 'undefined') {
      const { data: shrs, error: shrErr } = await sb
        .from('shares')
        .select('id, member_id, category, shares_count, total_amount, dividend_earned, status, members(full_name, member_number, phone), accounts(account_number)')
        .order('created_at', { ascending: false });
      if (!shrErr && Array.isArray(shrs) && shrs.length) {
        shrs.forEach(s => {
          const accNo = s.accounts?.account_number || s.id.slice(0, 10);
          if (!CBS_SHARES_DATA.some(x => x._dbId === s.id)) {
            CBS_SHARES_DATA.unshift({
              _dbId: s.id,
              name: s.members?.full_name || 'Member',
              custNo: s.members?.member_number || s.member_id.slice(0, 8).toUpperCase(),
              branch: '121212',
              phone: s.members?.phone || '',
              cat: s.category,
              accNo: accNo,
              bal: Number(s.total_amount || 0).toLocaleString('en-US'),
              div: Number(s.dividend_earned || 0).toLocaleString('en-US'),
              shares: String(s.shares_count || 1),
              amt: Number(s.total_amount || 0).toLocaleString('en-US'),
              regBy: 'CBS-Sync',
              status: s.status
            });
          }
        });
        if (typeof window.renderSharesTable === 'function') window.renderSharesTable();
      }
    }
  }

  // Trigger sync when staff profile is loaded
  window.vertexSyncFinancialData = syncStaffFinancialData;
  if (window.vertexSupabase) {
    window.vertexSupabase.auth.onAuthStateChange((event, session) => {
      if ((event === 'SIGNED_IN' || event === 'INITIAL_SESSION') && session?.user) {
        setTimeout(() => {
          if (window.vertexAuthProfile && window.vertexAuthProfile.role !== 'customer') {
            syncStaffFinancialData();
          }
        }, 400);
      }
    });
  }

  // Customer Portal Financial Loader
  window.vertexCustomerFinance = {
    async loadDashboard() {
      const sb = window.vertexSupabase;
      if (!sb || typeof appState === 'undefined') return null;
      const { data: accs } = await sb.from('accounts').select('id, balance, status').order('created_at', { ascending: false });
      const { data: shrs } = await sb.from('shares').select('shares_count, status');
      const { data: txns } = await sb.from('transactions').select('tx_ref, tx_type, amount, payment_gateway, status, created_at').order('created_at', { ascending: false }).limit(20);
      const { data: loans } = await sb.from('loans').select('outstanding_balance, status');

      if (Array.isArray(accs) && accs.length) {
        appState.dashboard.savingsBalance = accs.reduce((sum, a) => sum + Number(a.balance || 0), 0);
      }
      if (Array.isArray(shrs) && shrs.length) {
        appState.dashboard.sharesCount = shrs.reduce((sum, s) => sum + Number(s.shares_count || 0), 0);
      }
      if (Array.isArray(loans) && loans.length) {
        appState.dashboard.activeLoan = loans.filter(l => l.status === 'Active').reduce((sum, l) => sum + Number(l.outstanding_balance || 0), 0);
      }
      if (Array.isArray(txns) && txns.length) {
        appState.dashboard.transactions = txns.map(t => ({
          id: t.tx_ref,
          title: t.tx_type.replace('_', ' ').toUpperCase(),
          category: t.tx_type === 'share_purchase' ? 'shares' : (t.tx_type.includes('loan') ? 'loans' : 'savings'),
          account: 'Member Account',
          amount: Number(t.amount || 0),
          time: new Date(t.created_at).toLocaleDateString(),
          method: t.payment_gateway || 'Internal',
          ref: t.tx_ref,
          status: t.status,
          positive: t.tx_type === 'deposit' || t.tx_type === 'loan_disbursement'
        }));
      }
      if (typeof refreshDashboardBalances === 'function') refreshDashboardBalances();
      return { accs, shrs, txns, loans };
    }
  };

  // Super Admin Employee Management (backed by profiles + manage-staff-account Edge Function)
  window.vertexStaffAdmin = {
    async listStaff() {
      const sb = window.vertexSupabase;
      if (!sb || window.vertexAuthProfile?.role !== 'super_admin') return { data: [], error: new Error('Super Admin required') };
      return sb.from('profiles')
        .select('id, role, branch_id, staff_code, full_name, phone, account_status, branches(name, code)')
        .in('role', ['staff_officer', 'branch_manager', 'super_admin'])
        .order('created_at', { ascending: false });
    },
    async createStaff(payload) {
      const sb = window.vertexSupabase;
      if (!sb || window.vertexAuthProfile?.role !== 'super_admin') return { error: new Error('Super Admin required') };
      return sb.functions.invoke('manage-staff-account', { body: { action: 'create_staff', ...payload } });
    },
    async updateStaff(user_id, updates) {
      const sb = window.vertexSupabase;
      if (!sb || window.vertexAuthProfile?.role !== 'super_admin') return { error: new Error('Super Admin required') };
      return sb.functions.invoke('manage-staff-account', { body: { action: 'update_staff', user_id, ...updates } });
    },
    async resetPassword(email) {
      const sb = window.vertexSupabase;
      if (!sb || window.vertexAuthProfile?.role !== 'super_admin') return { error: new Error('Super Admin required') };
      return sb.functions.invoke('manage-staff-account', { body: { action: 'reset_password', email } });
    }
  };

  // ---- Staff management (Admin page): live table + New/Edit Staff modal ----
  const STAFF_ROLES = [
    ['staff_officer', 'Staff Officer'], ['customer_service_officer', 'Customer Service'],
    ['finance_officer', 'Finance Officer'], ['loan_officer', 'Loan Officer'],
    ['branch_manager', 'Branch Manager (admin)'], ['branch_admin', 'Branch Admin (admin)'],
    ['auditor', 'Auditor (read-only)']
  ];
  const escH = v => String(v ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  const toastMsg = (m, bad) => { if (typeof showToast === 'function') showToast(m, !!bad); };
  const isSuper = () => window.vertexAuthProfile?.role === 'super_admin';
  let staffCache = [];
  let branchCache = [];

  async function loadBranches() {
    const sb = window.vertexSupabase;
    if (!sb) return [];
    const { data } = await sb.from('branches').select('id, name, code').eq('is_active', true).order('name');
    branchCache = data || [];
    return branchCache;
  }

  async function loadStaff() {
    const tbody = document.getElementById('adminStaffTbody');
    if (!tbody) return;
    const sb = window.vertexSupabase;
    if (!sb || !window.vertexAuthProfile) { tbody.innerHTML = '<tr><td colspan="7" style="padding:16px;color:var(--mut)">Sign in to manage staff.</td></tr>'; return; }
    if (!isSuper()) { tbody.innerHTML = '<tr><td colspan="7" style="padding:16px;color:var(--mut)">Only a Super Admin can manage staff accounts.</td></tr>'; return; }
    tbody.innerHTML = '<tr><td colspan="7" style="padding:16px;color:var(--mut)">Loading staff…</td></tr>';
    await loadBranches();
    const { data, error } = await sb.from('profiles')
      .select('id, role, branch_id, staff_code, full_name, phone, account_status, created_at, branches(name), employee_roles!employee_roles_user_id_fkey(role), committee_members!committee_members_user_id_fkey(is_active)')
      .neq('role', 'customer').order('created_at', { ascending: false });
    if (error) { tbody.innerHTML = `<tr><td colspan="7" style="color:#B42318;padding:12px">${escH(error.message)}</td></tr>`; return; }
    staffCache = data || [];
    tbody.innerHTML = staffCache.map(st => {
      const roles = [...new Set([st.role, ...(st.employee_roles || []).map(r => r.role)])];
      const prot = st.role === 'super_admin';
      const active = st.account_status === 'active';
      return `<tr data-uid="${st.id}">
        <td>${escH(st.staff_code || '—')}</td>
        <td><b>${escH(st.full_name)}</b><div style="font-size:11px;color:var(--mut)">${escH(st.phone || '')}</div></td>
        <td>${escH(roles.join(', '))}</td>
        <td>${escH(st.branches?.name || 'HQ')}</td>
        <td>${st.committee_members?.is_active ? 'Committee' : '—'}</td>
        <td><span class="dash-status-pill ${active ? 'ok' : 'review'}">${escH(st.account_status)}</span></td>
        <td style="text-align:right;white-space:nowrap">${prot ? '<span style="font-size:11px;color:var(--mut)">Protected</span>' : `
          <button type="button" class="btn-table-action" data-st-act="edit">Edit</button>
          <button type="button" class="btn-table-action" data-st-act="status" data-next="${active ? 'suspended' : 'active'}">${active ? 'Lock' : 'Unlock'}</button>
          <button type="button" class="btn-table-action" data-st-act="reset">Reset PW</button>`}
        </td></tr>`;
    }).join('') || '<tr><td colspan="7" style="text-align:center;padding:16px">No staff found</td></tr>';
  }
  window.renderAdminStaff = loadStaff;
  window.vxLoadStaff = loadStaff;

  function closeStaffModal() { document.getElementById('vxStaffModal')?.remove(); }

  async function openStaffModal(editUid) {
    if (!isSuper()) { toastMsg('Only a Super Admin can add or edit staff', true); return; }
    if (!branchCache.length) await loadBranches();
    const ed = editUid ? staffCache.find(x => x.id === editUid) : null;
    const edRoles = ed ? [...new Set([ed.role, ...(ed.employee_roles || []).map(r => r.role)])] : ['staff_officer'];
    closeStaffModal();
    const wrap = document.createElement('div');
    wrap.id = 'vxStaffModal';
    wrap.style.cssText = 'position:fixed;inset:0;background:rgba(10,20,18,.55);z-index:9999;display:flex;align-items:center;justify-content:center;padding:16px';
    wrap.innerHTML = `
      <form id="vxStaffForm" style="background:#fff;border-radius:16px;max-width:560px;width:100%;max-height:92vh;overflow:auto;padding:22px;box-shadow:0 20px 60px rgba(0,0,0,.3)">
        <h3 style="margin:0 0 4px">${ed ? 'Edit Staff User' : 'New Staff User'}</h3>
        <p style="margin:0 0 14px;font-size:12.5px;color:#667">${ed ? 'Change roles, branch, limits or committee membership.' : 'Create a staff or admin login. Roles decide what they can see and do.'}</p>
        <div style="display:grid;grid-template-columns:1fr 1fr;gap:10px">
          ${ed ? '' : `
          <input class="pay-input" id="vxfEmail" type="email" placeholder="Email (login)" required style="grid-column:1/-1">
          <input class="pay-input" id="vxfName" type="text" placeholder="Full name" required>
          <input class="pay-input" id="vxfPhone" type="tel" placeholder="Phone (optional)">
          <input class="pay-input" id="vxfCode" type="text" placeholder="Staff code (optional, e.g. STF-105)" style="grid-column:1/-1">
          <div style="grid-column:1/-1;font-size:12.5px">
            <label style="margin-right:14px"><input type="radio" name="vxfMethod" value="password" checked> Create with temporary password</label>
            <label><input type="radio" name="vxfMethod" value="invite"> Send email invite</label>
            <div style="color:#667;margin-top:3px">Temporary password is shown once after creation; share it securely.</div>
          </div>`}
          <select class="pay-input" id="vxfBranch" required style="grid-column:1/-1">
            <option value="">Select branch…</option>
            ${branchCache.map(b => `<option value="${b.id}" ${ed && ed.branch_id === b.id ? 'selected' : ''}>${escH(b.name)} (${escH(b.code)})</option>`).join('')}
          </select>
          <div style="grid-column:1/-1">
            <div style="font-size:12.5px;font-weight:600;margin-bottom:6px">Roles (first one is primary)</div>
            <div style="display:grid;grid-template-columns:1fr 1fr;gap:6px;font-size:12.5px">
              ${STAFF_ROLES.map(([v, l]) => `<label><input type="checkbox" name="vxfRoles" value="${v}" ${edRoles.includes(v) ? 'checked' : ''}> ${l}</label>`).join('')}
            </div>
          </div>
          <input class="pay-input" id="vxfTx" type="number" min="0" placeholder="Tx approval limit (ETB)">
          <input class="pay-input" id="vxfLoan" type="number" min="0" placeholder="Loan approval limit (ETB)">
          <label style="grid-column:1/-1;font-size:12.5px"><input type="checkbox" id="vxfCommittee" ${ed?.committee_members?.is_active ? 'checked' : ''}> Loan approval committee member</label>
        </div>
        <div style="display:flex;gap:10px;justify-content:flex-end;margin-top:16px">
          <button type="button" class="btn-table-action" id="vxfCancel">Cancel</button>
          <button type="submit" class="btn-dash-primary" id="vxfSave" style="padding:9px 18px;font-size:13px">${ed ? 'Save Changes' : 'Create Staff User'}</button>
        </div>
      </form>`;
    document.body.appendChild(wrap);
    wrap.addEventListener('mousedown', e => { if (e.target === wrap) closeStaffModal(); });
    document.getElementById('vxfCancel').onclick = closeStaffModal;
    document.getElementById('vxStaffForm').addEventListener('submit', async e => {
      e.preventDefault();
      const roles = [...wrap.querySelectorAll('input[name="vxfRoles"]:checked')].map(c => c.value);
      if (!roles.length) { toastMsg('Select at least one role', true); return; }
      const saveBtn = document.getElementById('vxfSave');
      saveBtn.disabled = true;
      const common = {
        roles, branch_id: document.getElementById('vxfBranch').value,
        committee_member: document.getElementById('vxfCommittee').checked,
        tx_approval_limit: Number(document.getElementById('vxfTx').value || 0),
        loan_approval_limit: Number(document.getElementById('vxfLoan').value || 0)
      };
      let res;
      if (ed) {
        const upd = { ...common };
        if (!document.getElementById('vxfTx').value) delete upd.tx_approval_limit;
        if (!document.getElementById('vxfLoan').value) delete upd.loan_approval_limit;
        res = await window.vertexStaffAdmin.updateStaff(ed.id, upd);
      } else {
        res = await window.vertexStaffAdmin.createStaff({
          ...common,
          email: document.getElementById('vxfEmail').value.trim(),
          full_name: document.getElementById('vxfName').value.trim(),
          phone: document.getElementById('vxfPhone').value.trim(),
          staff_code: document.getElementById('vxfCode').value.trim() || undefined,
          method: wrap.querySelector('input[name="vxfMethod"]:checked')?.value || 'password'
        });
      }
      saveBtn.disabled = false;
      const err = res.data?.error || res.error?.message;
      if (err) { toastMsg(err, true); return; }
      if (!ed && res.data?.temp_password) {
        const email = document.getElementById('vxfEmail').value.trim();
        document.getElementById('vxStaffForm').innerHTML = `
          <h3 style="margin:0 0 8px">Staff user created</h3>
          <p style="font-size:13px;margin:0 0 10px">Login email: <b>${escH(email)}</b></p>
          <p style="font-size:13px;margin:0 0 6px">Temporary password (shown only once):</p>
          <input class="pay-input" id="vxfTemp" readonly value="${escH(res.data.temp_password)}" style="font-family:monospace;font-size:15px;width:100%">
          <div style="display:flex;gap:10px;justify-content:flex-end;margin-top:14px">
            <button type="button" class="btn-table-action" id="vxfCopy">Copy password</button>
            <button type="button" class="btn-dash-primary" id="vxfDone" style="padding:9px 18px;font-size:13px">Done</button>
          </div>`;
        document.getElementById('vxfCopy').onclick = () => { navigator.clipboard?.writeText(res.data.temp_password); toastMsg('Password copied'); };
        document.getElementById('vxfDone').onclick = closeStaffModal;
        loadStaff();
        return;
      }
      toastMsg(ed ? 'Staff updated' : 'Invitation sent');
      closeStaffModal();
      loadStaff();
    });
  }
  window.vxOpenStaffModal = () => openStaffModal(null);

  function initSuperAdminStaffUI() {
    const tbody = document.getElementById('adminStaffTbody');
    if (!tbody || tbody.dataset.vxWired) return;
    tbody.dataset.vxWired = '1';
    document.getElementById('cbsNavAdmin')?.addEventListener('click', () => setTimeout(loadStaff, 150));
    tbody.addEventListener('click', async e => {
      const btn = e.target.closest('[data-st-act]');
      const uid = btn?.closest('tr')?.dataset.uid;
      if (!btn || !uid) return;
      const act = btn.dataset.stAct;
      if (act === 'edit') return openStaffModal(uid);
      if (act === 'status') {
        const next = btn.dataset.next;
        const res = await window.vertexStaffAdmin.updateStaff(uid, { account_status: next });
        const err = res.data?.error || res.error?.message;
        toastMsg(err || (next === 'active' ? 'Account unlocked' : 'Account locked'), !!err);
        loadStaff();
      } else if (act === 'reset') {
        const email = prompt('Enter staff email to send password recovery:');
        if (!email) return;
        const res = await window.vertexStaffAdmin.resetPassword(email.trim());
        const err = res.data?.error || res.error?.message;
        toastMsg(err || 'Password recovery email sent', !!err);
      }
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', initSuperAdminStaffUI);
  else initSuperAdminStaffUI();

  // Persist "+ New Account" (#vxModal) and "+ Buy Shares / + New" (#vxShareModal) to Supabase
  function wireNewButtonsToSupabase() {
    const sb = window.vertexSupabase;
    if (!sb) return;

    const accForm = document.querySelector('#vxModal form');
    if (accForm && !accForm.dataset.sbWired) {
      accForm.dataset.sbWired = '1';
      accForm.addEventListener('submit', async () => {
        const prof = window.vertexAuthProfile;
        if (!prof || typeof CBS_ACCOUNTS_DATA === 'undefined' || !CBS_ACCOUNTS_DATA[0]) return;
        const newest = CBS_ACCOUNTS_DATA[0];
        const cust = (typeof REG_CUSTOMERS !== 'undefined') ? REG_CUSTOMERS.find(c => c.id === newest.custNo) : null;
        if (!cust?._dbId || !prof.branch_id) return;
        const { data, error } = await sb.from('accounts').insert({
          member_id: cust._dbId,
          branch_id: prof.branch_id,
          account_number: newest.accNo,
          category: newest.cat,
          account_type: newest.type || 'Personal',
          balance: Number(String(newest.balance).replace(/,/g, '')) || 0,
          status: 'Pending'
        }).select('id').single();
        if (error && typeof showToast === 'function') showToast('Supabase account save error: ' + error.message, true);
        else if (data) newest._dbId = data.id;
      });
    }

    const shareForm = document.querySelector('#vxShareModal form');
    if (shareForm && !shareForm.dataset.sbWired) {
      shareForm.dataset.sbWired = '1';
      shareForm.addEventListener('submit', async () => {
        const prof = window.vertexAuthProfile;
        if (!prof || typeof CBS_SHARES_DATA === 'undefined' || !CBS_SHARES_DATA[0]) return;
        const newest = CBS_SHARES_DATA[0];
        const acc = (typeof CBS_ACCOUNTS_DATA !== 'undefined') ? CBS_ACCOUNTS_DATA.find(a => a.accNo === newest.accNo) : null;
        const cust = (typeof REG_CUSTOMERS !== 'undefined') ? REG_CUSTOMERS.find(c => c.id === newest.custNo) : null;
        if (!cust?._dbId || !acc?._dbId || !prof.branch_id) return;
        const { data, error } = await sb.from('shares').insert({
          member_id: cust._dbId,
          account_id: acc._dbId,
          branch_id: prof.branch_id,
          category: newest.cat,
          shares_count: parseInt(newest.shares, 10) || 1,
          status: 'Pending',
          registered_by: prof.id
        }).select('id').single();
        if (error && typeof showToast === 'function') showToast('Supabase share save error: ' + error.message, true);
        else if (data) newest._dbId = data.id;
      });
    }
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', () => setTimeout(wireNewButtonsToSupabase, 300));
  else setTimeout(wireNewButtonsToSupabase, 300);

  // Unified Mobile -> Supabase -> Staff Portal Sync (Self-Registration Account/Shares & Deposits)
  function wireMobileToSupabase() {
    const sb = window.vertexSupabase;
    if (!sb) return;

    const origDeposit = window.executeDeposit;
    if (typeof origDeposit === 'function' && !window.__vxMobileDepositWired) {
      window.__vxMobileDepositWired = true;
      window.executeDeposit = async function () {
        const res = origDeposit.apply(this, arguments);
        const { data: sess } = await sb.auth.getSession();
        const uid = sess?.session?.user?.id;
        if (!uid) return res;
        const { data: mem } = await sb.from('members').select('id, branch_id').eq('user_id', uid).maybeSingle();
        if (!mem) return res;
        const { data: acc } = await sb.from('accounts').select('id, balance').eq('member_id', mem.id).limit(1).maybeSingle();
        if (!acc) return res;
        const amt = Math.max(100, parseInt(document.getElementById('customDepositAmt')?.value, 10) || 1000);
        await sb.from('transactions').insert({
          idempotency_key: 'MOB-DEP-' + Date.now() + '-' + Math.floor(Math.random() * 1000),
          account_id: acc.id,
          member_id: mem.id,
          branch_id: mem.branch_id,
          tx_ref: 'MOB-' + Math.floor(10000000 + Math.random() * 90000000),
          tx_type: 'deposit',
          amount: amt,
          balance_before: acc.balance,
          balance_after: Number(acc.balance) + amt,
          payment_gateway: 'Telebirr SuperApp',
          status: 'Pending'
        });
        return res;
      };
    }
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', () => setTimeout(wireMobileToSupabase, 400));
  else setTimeout(wireMobileToSupabase, 400);

  // Maker-Checker Transaction Queue & Loan Approval Committee Helpers
  window.vertexWorkflows = {
    async listPendingTransactions() {
      const sb = window.vertexSupabase;
      if (!sb) return { data: [] };
      return sb.from('transactions')
        .select('id, tx_ref, tx_type, amount, payment_gateway, status, created_at, maker_id, members(full_name), accounts(account_number), branches(name)')
        .eq('status', 'Pending')
        .order('created_at', { ascending: false });
    },
    async reviewTransaction(txId, decision, reason) {
      const sb = window.vertexSupabase;
      if (!sb) return { error: new Error('Supabase not initialized') };
      return sb.rpc('review_pending_transaction', { p_tx_id: txId, p_decision: decision, p_reason: reason || null });
    },
    async listLoansForCommittee() {
      const sb = window.vertexSupabase;
      if (!sb) return { data: [] };
      return sb.from('loans')
        .select('id, product_type, principal, interest_rate, term_months, status, created_at, members(full_name, member_number), loan_committee_votes(voter_id, vote, comment)')
        .in('status', ['Pending', 'Approved'])
        .order('created_at', { ascending: false });
    },
    async castCommitteeVote(loanId, vote, comment) {
      const sb = window.vertexSupabase;
      if (!sb) return { error: new Error('Supabase not initialized') };
      return sb.rpc('cast_loan_committee_vote', { p_loan_id: loanId, p_vote: vote, p_comment: comment || null });
    },
    async disburseLoan(loanId, gateway) {
      const sb = window.vertexSupabase;
      if (!sb) return { error: new Error('Supabase not initialized') };
      return sb.rpc('disburse_approved_loan', {
        p_idempotency_key: 'DISB-' + loanId + '-' + Date.now(),
        p_loan_id: loanId,
        p_gateway: gateway || 'Telebirr SuperApp'
      });
    }
  };
})();

