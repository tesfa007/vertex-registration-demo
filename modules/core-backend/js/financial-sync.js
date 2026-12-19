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

  // Wire Super Admin Staff Management UI inside #adminView
  function initSuperAdminStaffUI() {
    const adminSec = document.getElementById('adminView');
    if (!adminSec || document.getElementById('vxStaffAdminCard')) return;

    const card = document.createElement('div');
    card.id = 'vxStaffAdminCard';
    card.className = 'dash-card';
    card.style.marginTop = '16px';
    card.innerHTML = `
      <div class="dash-card-header" style="flex-wrap:wrap;gap:10px">
        <div>
          <h3 class="dash-card-title">Staff Employee Management (Supabase Auth + Profiles)</h3>
          <p class="dash-card-sub">Invite staff, assign roles/branches, suspend/activate accounts, and send password recovery emails</p>
        </div>
        <button type="button" class="btn-dash-primary" id="vxRefreshStaffBtn" style="padding:7px 14px;font-size:12px">Refresh Staff</button>
      </div>
      <form id="vxCreateStaffForm" style="display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:10px;margin-bottom:16px;padding:14px;background:#F6F9F8;border-radius:12px">
        <input class="pay-input" id="vxNewStaffEmail" type="email" placeholder="Staff Email" required>
        <input class="pay-input" id="vxNewStaffName" type="text" placeholder="Full Name" required>
        <input class="pay-input" id="vxNewStaffPhone" type="tel" placeholder="Phone (optional)">
        <select class="pay-input" id="vxNewStaffBranch" required><option value="">Select Branch...</option></select>
        <input class="pay-input" id="vxNewTxLimit" type="number" min="0" placeholder="Tx Approval Limit (ETB)">
        <input class="pay-input" id="vxNewLoanLimit" type="number" min="0" placeholder="Loan Approval Limit (ETB)">
        <div class="vx-role-pills" aria-label="Assign Roles">
          <label class="vx-role-pill"><input type="checkbox" name="vxRoles" value="customer_service_officer" checked> Customer Service</label>
          <label class="vx-role-pill"><input type="checkbox" name="vxRoles" value="finance_officer"> Finance Officer</label>
          <label class="vx-role-pill"><input type="checkbox" name="vxRoles" value="loan_officer"> Loan Officer</label>
          <label class="vx-role-pill"><input type="checkbox" name="vxRoles" value="branch_manager"> Branch Manager</label>
          <label class="vx-role-pill"><input type="checkbox" name="vxRoles" value="auditor"> Auditor (Read-Only)</label>
          <label class="vx-role-pill"><input type="checkbox" name="vxRoles" value="branch_admin"> Branch Admin</label>
          <label class="vx-role-pill" style="border-color:#00C864"><input type="checkbox" id="vxNewCommittee"> Loan Approval Committee</label>
        </div>
        <button type="submit" class="btn-dash-primary" style="padding:9px 16px;font-size:12.5px;grid-column:1 / -1;justify-self:start">+ Invite Staff &amp; Assign Roles</button>
      </form>
      <div class="dash-table-responsive">
        <table class="dash-table">
          <thead><tr><th>Name</th><th>Role</th><th>Branch</th><th>Status</th><th style="text-align:right">Actions</th></tr></thead>
          <tbody id="vxStaffAdminTbody"><tr><td colspan="5" style="text-align:center;padding:16px;color:var(--mut)">Open as Super Admin to load staff...</td></tr></tbody>
        </table>
      </div>
    `;
    adminSec.appendChild(card);

    async function loadStaffAndBranches() {
      const sb = window.vertexSupabase;
      if (!sb || window.vertexAuthProfile?.role !== 'super_admin') return;
      const { data: branches } = await sb.from('branches').select('id, name, code').eq('is_active', true);
      const brSel = document.getElementById('vxNewStaffBranch');
      if (brSel && Array.isArray(branches)) {
        brSel.innerHTML = '<option value="">Select Branch...</option>' + branches.map(b => `<option value="${b.id}">${b.name} (${b.code})</option>`).join('');
      }
      const { data: staff, error } = await window.vertexStaffAdmin.listStaff();
      const tbody = document.getElementById('vxStaffAdminTbody');
      if (!tbody) return;
      if (error) { tbody.innerHTML = `<tr><td colspan="5" style="color:#B42318;padding:12px">${error.message}</td></tr>`; return; }
      tbody.innerHTML = (staff || []).map(s => `
        <tr data-uid="${s.id}">
          <td><b>${s.full_name}</b><div style="font-size:11px;color:var(--mut)">${s.phone || ''}</div></td>
          <td>${s.role}</td>
          <td>${s.branches?.name || 'HQ'}</td>
          <td><span class="dash-status-pill ${s.account_status === 'active' ? 'ok' : 'review'}">${s.account_status}</span></td>
          <td style="text-align:right;white-space:nowrap">
            ${s.role !== 'super_admin' ? `
              <button type="button" class="btn-table-action" data-st-act="toggle-role" data-cur="${s.role}">Switch Role</button>
              <button type="button" class="btn-table-action" data-st-act="status" data-next="${s.account_status === 'active' ? 'suspended' : 'active'}">${s.account_status === 'active' ? 'Suspend' : 'Activate'}</button>
              <button type="button" class="btn-table-action" data-st-act="reset">Reset PW</button>
            ` : '<span style="font-size:11px;color:var(--mut)">Protected</span>'}
          </td>
        </tr>
      `).join('') || '<tr><td colspan="5" style="text-align:center;padding:16px">No staff found</td></tr>';
    }

    document.getElementById('vxRefreshStaffBtn')?.addEventListener('click', loadStaffAndBranches);
    document.getElementById('cbsNavAdmin')?.addEventListener('click', () => setTimeout(loadStaffAndBranches, 150));

    document.getElementById('vxCreateStaffForm')?.addEventListener('submit', async e => {
      e.preventDefault();
      const roles = [...document.querySelectorAll('input[name="vxRoles"]:checked')].map(c => c.value);
      if (!roles.length) {
        if (typeof showToast === 'function') showToast('Select at least one role', true);
        return;
      }
      const res = await window.vertexStaffAdmin.createStaff({
        email: document.getElementById('vxNewStaffEmail').value.trim(),
        full_name: document.getElementById('vxNewStaffName').value.trim(),
        phone: document.getElementById('vxNewStaffPhone').value.trim(),
        roles,
        branch_id: document.getElementById('vxNewStaffBranch').value,
        committee_member: document.getElementById('vxNewCommittee')?.checked || false,
        tx_approval_limit: Number(document.getElementById('vxNewTxLimit')?.value || 0),
        loan_approval_limit: Number(document.getElementById('vxNewLoanLimit')?.value || 0)
      });
      if (res.error || res.data?.error) {
        if (typeof showToast === 'function') showToast(res.data?.error || res.error.message, true);
      } else {
        if (typeof showToast === 'function') showToast('Staff invitation sent!');
        e.target.reset();
        loadStaffAndBranches();
      }
    });

    document.getElementById('vxStaffAdminTbody')?.addEventListener('click', async e => {
      const btn = e.target.closest('[data-st-act]');
      if (!btn) return;
      const uid = btn.closest('tr')?.dataset.uid;
      if (!uid) return;
      const act = btn.dataset.stAct;
      if (act === 'toggle-role') {
        const nextRole = btn.dataset.cur === 'staff_officer' ? 'branch_manager' : 'staff_officer';
        const res = await window.vertexStaffAdmin.updateStaff(uid, { role: nextRole });
        if (typeof showToast === 'function') showToast(res.error || res.data?.error ? (res.data?.error || res.error.message) : `Role updated to ${nextRole}`, !!(res.error || res.data?.error));
        loadStaffAndBranches();
      } else if (act === 'status') {
        const nextStatus = btn.dataset.next;
        const res = await window.vertexStaffAdmin.updateStaff(uid, { account_status: nextStatus });
        if (typeof showToast === 'function') showToast(res.error || res.data?.error ? (res.data?.error || res.error.message) : `Account ${nextStatus}`, !!(res.error || res.data?.error));
        loadStaffAndBranches();
      } else if (act === 'reset') {
        const email = prompt('Enter staff email to send password recovery:');
        if (!email) return;
        const res = await window.vertexStaffAdmin.resetPassword(email.trim());
        if (typeof showToast === 'function') showToast(res.error || res.data?.error ? (res.data?.error || res.error.message) : 'Password recovery email sent', !!(res.error || res.data?.error));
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

