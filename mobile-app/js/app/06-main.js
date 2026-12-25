    /* ========================================================
       VERTEX SACCO MOBILE APP LOGIC & STATE MACHINE
       ======================================================== */
    const APP_STORAGE_KEY = 'vertex_sacco_member_state';

    // 3D Coin Interactive Flip
    function flipCoin() {
      const coin = document.getElementById('vertexCoin');
      if (!coin) return;
      coin.classList.remove('manual-flip');
      void coin.offsetWidth; // Force CSS reflow to replay animation
      coin.classList.add('manual-flip');
      setTimeout(() => {
        coin.classList.remove('manual-flip');
      }, 900);
    }

    const appState = {
      sheetHistory: [],
      currentPane: null,
      channel: 'fayda',
      isRegistered: false,
      member: {
        fullName: '',
        phone: '',
        gender: 'Male',
        dob: '1994-03-15',
        occupation: '',
        city: 'Addis Ababa',
        subcity: '',
        nomineeName: '',
        nomineeRel: 'Spouse',
        nomineePhone: '',
        shares: 1,
        sharePrice: 1000,
        regFee: 200,
        monthlySavings: 1000,
        payMethod: 'Telebirr',
        password: '',
        memberNumber: ''
      },
      dashboard: {
        activeTab: 'home',
        activeHeroCard: 'savings',
        isBalanceHidden: false,
        savingsBalance: 1000,
        sharesCount: 1,
        sharePrice: 1000,
        activeLoan: 0,
        loanLimit: 3000,
        depositTarget: 'savings',
        depositAmt: 1000,
        transactions: [
          {
            id: 'TXN-8841-01',
            title: 'Savings Deposit',
            category: 'savings',
            account: 'Compulsory Savings',
            amount: 1000,
            time: 'Today, 10:45 AM',
            method: 'Telebirr SuperApp',
            ref: 'TB-99281744',
            status: 'Completed',
            positive: true
          },
          {
            id: 'TXN-8841-02',
            title: 'Share Capital',
            category: 'shares',
            account: 'Share Capital',
            amount: 1000,
            time: 'Today, 10:44 AM',
            method: 'Telebirr SuperApp',
            ref: 'TB-99281743',
            status: 'Completed',
            positive: false
          },
          {
            id: 'TXN-8841-03',
            title: 'Admission Fee',
            category: 'fee',
            account: 'Registration Fee',
            amount: 200,
            time: 'Today, 10:43 AM',
            method: 'Telebirr SuperApp',
            ref: 'TB-99281742',
            status: 'Completed',
            positive: false
          }
        ]
      }
    };

    // Check lifecycle on load: if returning member, automatically show PIN/Password screen!
    function initLifecycle() {
      try {
        const saved = localStorage.getItem(APP_STORAGE_KEY);
        if (saved) {
          const data = JSON.parse(saved);
          if (data && data.isRegistered) {
            appState.isRegistered = true;
            appState.member = data.member;

            // Always open to the main front intro menu on refresh (not directly to password prompt)
            return;
          }
        }
      } catch (e) { }
    }


    // --------------------------------------------------------
    // VERIFICATION CHANNEL SELECTION & REGISTRATION FLOW
    // --------------------------------------------------------
    function selectChannel(type) {
      appState.channel = type;
      const optFayda = document.getElementById('optFayda');
      const optManual = document.getElementById('optManual');
      const subFaydaBox = document.getElementById('subFaydaBox');
      const subPhoneBox = document.getElementById('subPhoneBox');

      if (optFayda) optFayda.classList.toggle('active', type === 'fayda');
      if (optManual) optManual.classList.toggle('active', type === 'manual');

      if (subFaydaBox) {
        subFaydaBox.hidden = (type !== 'fayda');
        subFaydaBox.style.display = (type === 'fayda' ? 'block' : 'none');
      }
      if (subPhoneBox) {
        subPhoneBox.hidden = (type !== 'manual');
        subPhoneBox.style.display = (type === 'manual' ? 'block' : 'none');
      }
    }

    function focusNext(el, nextId) {
      if (!el) return;

      // Handle multi-digit paste or typing
      if (el.value.length > 1) {
        const raw = el.value.replace(/\D/g, '');
        if (raw.length > 1) {
          const isFayda = el.id.startsWith('f');
          const prefix = isFayda ? 'f' : 'p';
          for (let i = 0; i < 6 && i < raw.length; i++) {
            const inp = document.getElementById(prefix + (i + 1));
            if (inp) inp.value = raw[i];
          }
          const focusTarget = document.getElementById(prefix + Math.min(raw.length, 6));
          if (focusTarget) focusTarget.focus();
          if (raw.length >= 4) {
            if (isFayda) verifyFaydaOtp();
            else verifyPhoneOtp();
          }
          return;
        } else {
          el.value = raw;
        }
      }

      // Auto-advance cursor
      if (el.value.length === 1 && nextId) {
        const next = document.getElementById(nextId);
        if (next) {
          next.focus();
          next.select();
        }
      }
    }

    function handleOtpKey(e, prevId) {
      if (e.key === 'Backspace' && (!e.target.value || e.target.value === '') && prevId) {
        const prev = document.getElementById(prevId);
        if (prev) {
          prev.focus();
          prev.value = '';
        }
      }
    }

    function proceedToVerification() {
      selectChannel(appState.channel || 'fayda');
      openStepSheet('stepVerify');
    }

    function demoResetFreshUser() {
      try {
        localStorage.removeItem(APP_STORAGE_KEY);
      } catch (e) { }
      appState.isRegistered = false;
      appState.member = {};
      openStepSheet('stepChannel');
    }

    function lockSessionPrompt() {
      openMemberLoginSheet();
    }

    function showToast(msg) {
      let toast = document.getElementById('saccoGlobalToast');
      if (!toast) {
        toast = document.createElement('div');
        toast.id = 'saccoGlobalToast';
        toast.style.cssText = 'position:fixed;bottom:85px;left:50%;transform:translateX(-50%);background:rgba(16,29,18,0.92);color:#53FE7A;padding:9px 18px;border-radius:9999px;font-size:12px;font-weight:700;z-index:999999;box-shadow:0 8px 20px rgba(0,0,0,0.22);border:0.5px solid rgba(83,254,122,0.3);pointer-events:none;transition:opacity 0.2s ease;opacity:0;will-change:opacity;';
        document.body.appendChild(toast);
      }
      toast.textContent = msg;
      toast.style.opacity = '1';
      clearTimeout(toast._timer);
      toast._timer = setTimeout(() => { toast.style.opacity = '0'; }, 1400);
    }

    // --------------------------------------------------------
    // SACCO CORE FACILITIES MODAL HANDLERS
    // --------------------------------------------------------
    function openPassbookModal() {
      const modal = document.getElementById('modalPassbook');
      if (modal) modal.classList.add('active');
    }
    function closePassbookModal() {
      const modal = document.getElementById('modalPassbook');
      if (modal) modal.classList.remove('active');
    }

    function openGuarantorModal() {
      const modal = document.getElementById('modalGuarantor');
      if (modal) modal.classList.add('active');
    }
    function closeGuarantorModal() {
      const modal = document.getElementById('modalGuarantor');
      if (modal) modal.classList.remove('active');
    }

    function openDividendModal() {
      const modal = document.getElementById('modalDividend');
      if (modal) modal.classList.add('active');
    }
    function closeDividendModal() {
      const modal = document.getElementById('modalDividend');
      if (modal) modal.classList.remove('active');
    }

    function openDeskModal() {
      const modal = document.getElementById('modalDesk');
      if (modal) modal.classList.add('active');
    }
    function closeDeskModal() {
      const modal = document.getElementById('modalDesk');
      if (modal) modal.classList.remove('active');
    }

    // Open Sheet Modal
    function openStepSheet(paneId, isBack = false) {
      const stage = document.getElementById('phoneStage');
      stage.classList.add('sheet-active');

      if (!isBack && appState.currentPane && appState.currentPane !== paneId) {
        appState.sheetHistory.push(appState.currentPane);
      }
      appState.currentPane = paneId;

      // Panes map
      const panes = [
        'paneStepChannel',
        'paneStepVerify',
        'paneStepPassword',
        'paneStepPersonal',
        'paneStepAddress',
        'paneStepShares',
        'paneStepAuthorize',
        'paneStepPayment',
        'paneStepPassbook',
        'paneStepLogin',
        'paneStepDashboard'
      ];

      panes.forEach(p => {
        const el = document.getElementById(p);
        if (el) el.hidden = (p !== ('pane' + paneId.charAt(0).toUpperCase() + paneId.slice(1)));
      });

      // Dynamic titles & progress sync
      const titles = {
        'stepChannel': 'Verification channel',
        'stepVerify': 'Verify identity',
        'stepPassword': 'Create password',
        'stepPersonal': 'Personal info',
        'stepAddress': 'Address & nominee',
        'stepShares': 'Shares & savings',
        'stepAuthorize': 'Authorize & sign',
        'stepPayment': 'Payment gateway',
        'stepPassbook': 'Passbook issued',
        'stepLogin': 'Member sign in',
        'stepDashboard': 'Member Dashboard'
      };

      document.getElementById('sheetTitle').textContent = titles[paneId] || 'Registration';

      const backBtn = document.getElementById('sheetBackBtn');
      backBtn.style.visibility = (paneId === 'stepChannel' || paneId === 'stepLogin' || paneId === 'stepDashboard' || paneId === 'stepPassbook') ? 'hidden' : 'visible';

      // Toggle generic sheet nav bar (dashboard has its own native app bar)
      const navBar = document.getElementById('sheetNavBar');
      if (navBar) {
        navBar.style.display = (paneId === 'stepDashboard') ? 'none' : 'flex';
      }

      // Make login and dashboard clean full-screen sheets per user preference
      const card = document.getElementById('sheetCard');
      if (card) {
        card.classList.toggle('is-fullscreen', paneId === 'stepLogin' || paneId === 'stepDashboard');
        card.classList.toggle('is-dashboard-mode', paneId === 'stepDashboard');
      }

      syncStorySegments(paneId);
    }

    function closeStepSheet() {
      const stage = document.getElementById('phoneStage');
      stage.classList.remove('sheet-active');
      const card = document.getElementById('sheetCard');
      if (card) {
        card.classList.remove('is-fullscreen');
        card.classList.remove('is-dashboard-mode');
      }
      const navBar = document.getElementById('sheetNavBar');
      if (navBar) navBar.style.display = 'flex';
      appState.sheetHistory = [];
      appState.currentPane = null;
    }

    function navigateBackSheet() {
      if (appState.sheetHistory.length > 0) {
        const prev = appState.sheetHistory.pop();
        openStepSheet(prev, true);
      } else {
        closeStepSheet();
      }
    }

    function syncStorySegments(paneId) {
      const map = {
        'stepChannel': 1,
        'stepVerify': 1,
        'stepPersonal': 2,
        'stepAddress': 3,
        'stepShares': 4,
        'stepAuthorize': 4,
        'stepPayment': 5,
        'stepPassword': 5
      };
      const segBar = document.getElementById('seg1')?.parentElement;
      if (segBar) {
        segBar.style.display = (paneId === 'stepDashboard' || paneId === 'stepLogin') ? 'none' : '';
      }
      const currentStep = map[paneId] || 0;
      for (let i = 1; i <= 5; i++) {
        const seg = document.getElementById('seg' + i);
        if (!seg) continue;
        seg.classList.toggle('active', i === currentStep);
        seg.classList.toggle('done', i < currentStep);
      }
    }





    // --------------------------------------------------------
    // VERTEX THEME SWITCHER & PROFILE SETTINGS CONTROLLER
    // --------------------------------------------------------
    let currentAppTheme = 'dark';
    const THEME_KEY = 'VERTEX_APP_THEME_V3';

    function vxSetAiMascotColors(isLight) {
      const stops = document.querySelectorAll('#vtxAiMascotGrad stop');
      if (stops.length >= 3) {
        if (isLight) {
          stops[0].setAttribute('stop-color', '#1E6F68');
          stops[1].setAttribute('stop-color', '#154F4B');
          stops[2].setAttribute('stop-color', '#0C3433');
        } else {
          stops[0].setAttribute('stop-color', '#3EE367');
          stops[1].setAttribute('stop-color', '#2BA74A');
          stops[2].setAttribute('stop-color', '#2F4E33');
        }
      }
    }

    function setAppTheme(theme, silent) {
      const isLight = theme === 'light';
      currentAppTheme = isLight ? 'light' : 'dark';
      const stage = document.getElementById('phoneStage');
      document.querySelectorAll('.sacco-dashboard-app, #phoneStage').forEach(el => el.setAttribute('data-theme', 'dark'));
      if (window.vxLight) {
        window.vxLight(isLight);
      } else if (stage) {
        stage.classList.toggle('vx-light', isLight);
        stage.classList.toggle('vx2', isLight);
      }
      if (typeof window.vxApplyServiceTiles === 'function') window.vxApplyServiceTiles(isLight);
      vxSetAiMascotColors(isLight);
      const btnLight = document.getElementById('btnThemeLight');
      const btnDark = document.getElementById('btnThemeDark');
      if (btnLight) btnLight.classList.toggle('active', isLight);
      if (btnDark) btnDark.classList.toggle('active', !isLight);
      try { localStorage.setItem(THEME_KEY, currentAppTheme); } catch (e) { }
      if (!silent && typeof showToast === 'function') {
        showToast(isLight ? 'Light mode enabled' : 'Vertex Dark enabled');
      }
    }

    function initTheme() {
      let saved = 'dark';
      try { saved = localStorage.getItem(THEME_KEY) || 'dark'; } catch (e) { }
      setAppTheme(saved === 'light' ? 'light' : 'dark', true);
    }

    function toggleBiometricSetting(enabled) {
      if (typeof showToast === 'function') {
        showToast(enabled ? 'Biometric Touch ID enabled' : 'Biometrics disabled');
      }
    }

    function togglePrivacySetting(enabled) {
      if (typeof toggleBalancePrivacy === 'function' && enabled) {
        toggleBalancePrivacy();
      }
      if (typeof showToast === 'function') {
        showToast(enabled ? 'Balance masked by default' : 'Balance unmasked');
      }
    }

    function toggleNotifSetting(enabled) {
      if (typeof showToast === 'function') {
        showToast(enabled ? 'Notifications enabled' : 'Notifications muted');
      }
    }

    // Auto init theme on ready
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', initTheme);
    } else {
      initTheme();
    }

    // --------------------------------------------------------
    // VERTEX WIN & EARN (AFFILIATE REWARDS) CONTROLLER
    // --------------------------------------------------------
    let affiliateCommissionsBalance = 2500;

    function openWinAndEarnModal() {
      const codeEl = document.getElementById('myCouponCode');
      if (codeEl) {
        const memNum = (appState && appState.member && appState.member.memberNumber) || '8841';
        const cleanNum = memNum.replace(/\D/g, '').slice(-4) || '8841';
        codeEl.textContent = `VTX-WIN${cleanNum}`;
      }
      const modal = document.getElementById('modalWinAndEarn');
      if (modal) modal.classList.add('active');
    }

    function closeWinAndEarnModal() {
      const modal = document.getElementById('modalWinAndEarn');
      if (modal) modal.classList.remove('active');
    }

    function copyAffiliateCoupon() {
      const codeEl = document.getElementById('myCouponCode');
      const code = (codeEl && codeEl.textContent.trim()) || 'VTX-WIN8841';

      if (navigator.clipboard) {
        navigator.clipboard.writeText(code);
      }

      const btn = document.getElementById('btnCopyCoupon');
      if (btn) {
        const origText = btn.innerHTML;
        btn.innerHTML = '<span>Copied!</span>';
        setTimeout(() => { btn.innerHTML = origText; }, 2000);
      }
      if (typeof showToast === 'function') {
        showToast(`Coupon ${code} copied to clipboard!`);
      }
    }

    function copyInviteLink() {
      const codeEl = document.getElementById('myCouponCode');
      const code = (codeEl && codeEl.textContent.trim()) || 'VTX-WIN8841';
      const url = `https://vertex-sacco.org/join?coupon=${code}`;

      if (navigator.clipboard) {
        navigator.clipboard.writeText(url);
      }
      if (typeof showToast === 'function') {
        showToast('Affiliate invitation link copied!');
      }
    }

    function shareAffiliateLink(platform) {
      const codeEl = document.getElementById('myCouponCode');
      const code = (codeEl && codeEl.textContent.trim()) || 'VTX-WIN8841';
      const shareText = `Join Vertex SACCO Cooperative with my coupon code [${code}] and receive an instant ETB 100 welcome bonus! https://vertex-sacco.org/join?coupon=${code}`;

      if (navigator.share) {
        navigator.share({
          title: 'Vertex SACCO Member Invitation',
          text: shareText,
          url: `https://vertex-sacco.org/join?coupon=${code}`
        }).catch(() => { });
      } else {
        copyInviteLink();
      }
    }

    function redeemPromoCoupon() {
      const input = document.getElementById('redeemCouponInput');
      const msg = document.getElementById('couponRedeemMsg');
      if (!input || !msg) return;

      const code = input.value.trim().toUpperCase();
      if (!code || code.length < 4) {
        msg.style.display = 'block';
        msg.style.color = '#DC2626';
        msg.textContent = 'Please enter a valid coupon code.';
        return;
      }

      // Credit ETB 100 welcome bonus
      msg.style.display = 'block';
      msg.style.color = '#1F7C36';
      msg.textContent = `Coupon ${code} applied successfully! ETB 100.00 credited to your savings balance.`;

      if (appState && appState.dashboard) {
        appState.dashboard.savingsBalance = (appState.dashboard.savingsBalance || 1000) + 100;
        const heroBal = document.getElementById('dashHeroBalance');
        if (heroBal) heroBal.textContent = `ETB ${appState.dashboard.savingsBalance.toLocaleString()}.00`;
      }

      if (typeof showToast === 'function') {
        showToast(`Bonus ETB 100.00 added to savings!`);
      }
      input.value = '';
    }

    function withdrawAffiliateCommissions() {
      if (affiliateCommissionsBalance <= 0) {
        if (typeof showToast === 'function') {
          showToast('No commissions pending withdrawal.');
        }
        return;
      }

      const amt = affiliateCommissionsBalance;
      affiliateCommissionsBalance = 0;

      const totalEl = document.getElementById('affiliateTotalEarnings');
      if (totalEl) totalEl.textContent = 'ETB 0.00';

      if (appState && appState.dashboard) {
        appState.dashboard.savingsBalance = (appState.dashboard.savingsBalance || 1000) + amt;
        const heroBal = document.getElementById('dashHeroBalance');
        if (heroBal) heroBal.textContent = `ETB ${appState.dashboard.savingsBalance.toLocaleString()}.00`;
      }

      if (typeof showToast === 'function') {
        showToast(`ETB ${amt.toLocaleString()}.00 transferred to your savings!`);
      }
    }

    // --------------------------------------------------------
    // VERTEX OFFICIAL SAVINGS ACCOUNTS SYSTEM CONTROLLER
    // --------------------------------------------------------
    const SAVINGS_PLANS = {
      member: {
        id: 'member',
        name: 'Member Regular Savings',
        apy: 8.5,
        minDeposit: 1000,
        prefix: 'SAV-REG',
        label: 'Monthly pledge',
        btnText: 'Update pledge'
      },
      kids: {
        id: 'kids',
        name: 'Kids Future Savings',
        apy: 9.5,
        minDeposit: 500,
        prefix: 'SAV-KID',
        label: 'Opening deposit',
        btnText: 'Open account'
      },
      voluntary: {
        id: 'voluntary',
        name: 'Voluntary Flexible Savings',
        apy: 7.5,
        minDeposit: 200,
        prefix: 'SAV-VOL',
        label: 'Opening deposit',
        btnText: 'Open vault'
      }
    };

    let activeSavingsPlanId = 'member';
    let currentKidRelationship = 'Parent';

    function openSavingsAccountsModal() {
      showSavingsView('list');
      const modal = document.getElementById('modalSavingsAccounts');
      if (modal) modal.classList.add('active');
    }

    function closeSavingsAccountsModal() {
      const modal = document.getElementById('modalSavingsAccounts');
      if (modal) modal.classList.remove('active');
    }

    function showSavingsView(view) {
      const vList = document.getElementById('savingsListView');
      const vApply = document.getElementById('savingsApplyView');
      const vSuccess = document.getElementById('savingsSuccessView');
      const titleEl = document.getElementById('savingsModalMainTitle');
      const subTitleEl = document.getElementById('savingsModalSubTitle');
      const scrollBody = document.getElementById('savingsModalScrollBody');

      if (vList) vList.style.display = (view === 'list' ? 'block' : 'none');
      if (vApply) vApply.style.display = (view === 'apply' ? 'block' : 'none');
      if (vSuccess) vSuccess.style.display = (view === 'success' ? 'block' : 'none');

      if (view === 'list') {
        if (titleEl) titleEl.textContent = 'Savings';
        if (subTitleEl) subTitleEl.textContent = 'Pick a plan';
      } else if (view === 'apply') {
        const plan = SAVINGS_PLANS[activeSavingsPlanId];
        if (titleEl && plan) titleEl.textContent = plan.name.replace(/^(Member|Voluntary) /,'');
        if (subTitleEl) subTitleEl.textContent = 'Set it up';
      } else if (view === 'success') {
        if (titleEl) titleEl.textContent = 'Savings';
        if (subTitleEl) subTitleEl.textContent = 'Done';
      }

      if (scrollBody) scrollBody.scrollTop = 0;
    }

    function selectSavingsProduct(planId) {
      activeSavingsPlanId = planId;
      const plan = SAVINGS_PLANS[planId];
      if (!plan) return;

      const apyBadge = document.getElementById('applyPlanApyBadge');
      const depositLabel = document.getElementById('savingsDepositLabel');
      const depositInput = document.getElementById('savingsInitialDeposit');
      const growthApy = document.getElementById('growthPlanApy');
      const btnText = document.getElementById('btnSubmitSavingsText');
      const fKids = document.getElementById('fieldsKids');
      const fVol = document.getElementById('fieldsVoluntary');

      if (apyBadge) apyBadge.textContent = `${plan.apy.toFixed(1)}% APY`;
      if (growthApy) growthApy.textContent = `${plan.apy.toFixed(1)}%`;
      if (depositLabel) depositLabel.textContent = plan.label;
      if (depositInput) {
        depositInput.min = plan.minDeposit;
        depositInput.value = plan.minDeposit;
      }
      if (btnText) btnText.textContent = plan.btnText;

      if (fKids) fKids.style.display = (planId === 'kids' ? 'flex' : 'none');
      if (fVol) fVol.style.display = (planId === 'voluntary' ? 'flex' : 'none');

      updateSavingsProjection();
      showSavingsView('apply');
    }

    function vxSavStep(d) {
      const i = document.getElementById('savingsInitialDeposit'); if (!i) return;
      const p = SAVINGS_PLANS[activeSavingsPlanId];
      const next = Math.max(p.minDeposit, (parseFloat(i.value) || p.minDeposit) + d);
      if (d > 0 && next > VX_MAX_PLEDGE) { vxMaxHit(); return; }
      i.value = next;
      updateSavingsProjection();
    }

    function backToSavingsList() {
      showSavingsView('list');
    }

    function setKidRel(btn, rel) {
      currentKidRelationship = rel;
      const parent = btn.parentElement;
      if (parent) {
        parent.querySelectorAll('.savings-goal-tag').forEach(b => b.classList.remove('active'));
      }
      btn.classList.add('active');
    }

    function setGoalTag(goal) {
      const inp = document.getElementById('voluntaryGoalName');
      if (inp) inp.value = goal;
    }

    function updateSavingsProjection() {
      const plan = SAVINGS_PLANS[activeSavingsPlanId];
      if (!plan) return;

      const depInput = document.getElementById('savingsInitialDeposit');
      const P = Math.max(parseFloat(depInput && depInput.value) || plan.minDeposit, 100);
      const r = plan.apy / 100;

      // Compound future balance formula: A = P * (1 + r)^t
      const amt1 = P * Math.pow(1 + r, 1);
      const amt3 = P * Math.pow(1 + r, 3);
      const amt5 = P * Math.pow(1 + r, 5);

      const earn1 = amt1 - P;
      const earn3 = amt3 - P;
      const earn5 = amt5 - P;

      const fmt = (n) => Math.round(n) >= 1e7
        ? new Intl.NumberFormat('en-US', { notation: 'compact', maximumFractionDigits: 2 }).format(n)
        : Math.round(n).toLocaleString('en-US');

      const p1 = document.getElementById('proj1Yr');
      const p3 = document.getElementById('proj3Yr');
      const p5 = document.getElementById('proj5Yr');
      const e1 = document.getElementById('projEarn1Yr');
      const e3 = document.getElementById('projEarn3Yr');
      const e5 = document.getElementById('projEarn5Yr');

      if (p1) p1.textContent = fmt(amt1);
      if (p3) p3.textContent = fmt(amt3);
      if (p5) p5.textContent = fmt(amt5);

      if (e1) e1.textContent = `+${fmt(earn1)}`;
      if (e3) e3.textContent = `+${fmt(earn3)}`;
      if (e5) e5.textContent = `+${fmt(earn5)}`;
      requestAnimationFrame(vxFitSavings);
    }

    function submitSavingsApplication() {
      const plan = SAVINGS_PLANS[activeSavingsPlanId];
      if (!plan) return;

      const depInput = document.getElementById('savingsInitialDeposit');
      const initialAmt = parseFloat(depInput && depInput.value) || plan.minDeposit;
      const randomSuffix = Math.floor(1000 + Math.random() * 9000);
      const accNum = `${plan.prefix}-2026-${randomSuffix}`;

      if (typeof CUSTOM_SAVING_ACCOUNTS !== 'undefined') {
        CUSTOM_SAVING_ACCOUNTS.unshift({
          id: accNum,
          name: plan.title || plan.name || 'New Saving Account',
          rate: (plan.apy || '9.5%') + ' p.a.',
          balance: initialAmt,
          pledge: plan.minDeposit || 300,
          status: 'Active'
        });
        if (typeof renderCustomSavingsCards === 'function') renderCustomSavingsCards();
      }

      let beneficiary = (appState && appState.member && appState.member.fullName) || 'Selam Tesfaye';
      if (activeSavingsPlanId === 'kids') {
        const kName = document.getElementById('kidFullName').value.trim();
        if (kName) beneficiary = `${kName} (Minor · Guardian: ${beneficiary})`;
        else beneficiary = `Nahom Tesfaye (Minor)`;
      } else if (activeSavingsPlanId === 'voluntary') {
        const vGoal = document.getElementById('voluntaryGoalName').value.trim();
        if (vGoal) beneficiary = `${beneficiary} · [${vGoal}]`;
      }

      const sNum = document.getElementById('succSavAccNum');
      const sPlan = document.getElementById('succSavPlanName');
      const sBen = document.getElementById('succSavBeneficiary');
      const sApy = document.getElementById('succSavApy');
      const sBal = document.getElementById('succSavInitialBal');

      if (sNum) sNum.textContent = accNum;
      if (sPlan) sPlan.textContent = plan.name;
      if (sBen) sBen.textContent = beneficiary;
      if (sApy) sApy.textContent = `${plan.apy.toFixed(2)}% Compound p.a.`;
      if (sBal) sBal.textContent = `ETB ${initialAmt.toLocaleString()}.00`;

      showSavingsView('success');
      if (typeof showToast === 'function') {
        showToast(`${plan.name} activated: ${accNum}`);
      }
    }


    // --------------------------------------------------------
    // VERTEX OFFICIAL SACCO LOAN FACILITIES (APPLE MINIMALIST)
    // --------------------------------------------------------
    const SACCO_LOAN_PRODUCTS = [
      {
        id: 'consumer',
        title: 'Personal Loan',
        category: 'Personal & Medical',
        icon: '<svg class="vi" width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-user"/></svg>',
        maxLimit: 2000000,
        defaultAmount: 500000,
        rate: 13.5,
        maxMonths: 48,
        defaultMonths: 24,
        savingsReqPercent: 18,
        tenures: [12, 24, 36, 48],
        collateral: 'Backed by Member Savings (up to 95%) or Salary Guarantee',
        badge: 'Up to 2M'
      },
      {
        id: 'business',
        title: 'Business Loan',
        category: 'Commercial & Trade',
        icon: '<svg class="vi" width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-briefcase"/></svg>',
        maxLimit: 3000000,
        defaultAmount: 1000000,
        rate: 13.5,
        maxMonths: 48,
        defaultMonths: 36,
        savingsReqPercent: 15,
        tenures: [12, 24, 36, 48],
        collateral: 'Backed by Business License & Fixed Asset Guarantee',
        badge: 'Up to 3M'
      },
      {
        id: 'auto',
        title: 'Vehicle & Auto',
        category: 'Private & Fleet',
        icon: '<svg class="vi" width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-truck"/></svg>',
        maxLimit: 4000000,
        defaultAmount: 1500000,
        rate: 14.0,
        maxMonths: 108,
        defaultMonths: 48,
        savingsReqPercent: 20,
        tenures: [24, 48, 72, 96, 108],
        collateral: 'Backed by Vehicle Libre Title & Comprehensive Insurance',
        badge: 'Up to 9 Yrs'
      },
      {
        id: 'housing',
        title: 'Home Mortgage',
        category: 'Purchase & Build',
        icon: '<svg class="vi" width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-home"/></svg>',
        maxLimit: 4000000,
        defaultAmount: 2000000,
        rate: 14.0,
        maxMonths: 96,
        defaultMonths: 60,
        savingsReqPercent: 18,
        tenures: [24, 48, 72, 84, 96],
        collateral: 'Backed by Property Title Deed (Carta) & Building Plan',
        badge: 'Up to 8 Yrs'
      },
      {
        id: 'condo',
        title: 'Condominium',
        category: 'Site Allocation',
        icon: '<svg class="vi" width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-building"/></svg>',
        maxLimit: 3000000,
        defaultAmount: 1200000,
        rate: 13.5,
        maxMonths: 60,
        defaultMonths: 36,
        savingsReqPercent: 20,
        tenures: [12, 24, 36, 48, 60],
        collateral: 'Backed by Official Housing Agency Allocation Letter',
        badge: 'Up to 5 Yrs'
      },
      {
        id: 'investment',
        title: 'Investment',
        category: 'Capital & Expansion',
        icon: '<svg class="vi" width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-trend-up"/></svg>',
        maxLimit: 6000000,
        defaultAmount: 2500000,
        rate: 13.5,
        maxMonths: 120,
        defaultMonths: 60,
        savingsReqPercent: 20,
        tenures: [36, 60, 84, 108, 120],
        collateral: 'Backed by Shares, Feasibility Study or Collateral',
        badge: 'Up to 10 Yrs'
      },
      {
        id: 'salary',
        title: 'Salary Advance',
        category: 'Instant Payroll',
        icon: '<svg class="vi" width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-bolt"/></svg>',
        maxLimit: 500000,
        defaultAmount: 150000,
        rate: 13.5,
        maxMonths: 12,
        defaultMonths: 12,
        savingsReqPercent: 15,
        tenures: [3, 6, 9, 12],
        collateral: 'Backed by Employer Irrevocable Payroll Letter',
        badge: 'Quick 12 Mo'
      },
      {
        id: 'professionals',
        title: 'Professional',
        category: 'Medical & Teachers',
        icon: '<svg class="vi" width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-medal"/></svg>',
        maxLimit: 5000000,
        defaultAmount: 2000000,
        rate: 14.0,
        maxMonths: 60,
        defaultMonths: 36,
        savingsReqPercent: 15,
        tenures: [12, 24, 36, 48, 60],
        collateral: 'Backed by Professional Practice License & Experience',
        badge: 'Special Sector'
      }
    ];

    let activeSelectedLoan = null;
    let activeLoanSelectedMonths = 24;
    let activeLoanSelectedAmount = 500000;

    function openLoanCatalogModal() {
      renderLoanCatalogList();
      showLoanCatalogView('catalog');
      const modal = document.getElementById('modalLoanProducts');
      if (modal) modal.classList.add('active');
    }

    function closeLoanCatalogModal() {
      const modal = document.getElementById('modalLoanProducts');
      if (modal) modal.classList.remove('active');
    }

    function renderLoanCatalogList() {
      const container = document.getElementById('loanCatalogCardsContainer');
      if (!container) return;

      container.innerHTML = SACCO_LOAN_PRODUCTS.map(p => `
    <button type="button" class="vx-loan" onclick="selectLoanProduct('${p.id}')">
      <span class="vx-loan-ico">${p.icon}</span>
      <b class="vx-loan-t">${p.title}</b>
      <span class="vx-loan-rate">${p.rate.toFixed(1)}<small>%</small></span>
      <span class="vx-loan-m">Up to ${(p.maxLimit / 1000000).toFixed(1)}M · ${p.maxMonths} mo</span>
    </button>
  `).join('');
    }

    function showLoanCatalogView(view) {
      const vList = document.getElementById('loanCatalogListView');
      const vProcess = document.getElementById('loanProcessView');
      const vSuccess = document.getElementById('loanSuccessView');
      const titleEl = document.getElementById('loanModalMainTitle');
      const subTitleEl = document.getElementById('loanModalSubTitle');
      const scrollBody = document.getElementById('loanModalScrollBody');

      if (vList) vList.style.display = (view === 'catalog' ? 'block' : 'none');
      if (vProcess) vProcess.style.display = (view === 'process' ? 'block' : 'none');
      if (vSuccess) vSuccess.style.display = (view === 'success' ? 'block' : 'none');

      if (view === 'catalog') {
        if (titleEl) titleEl.textContent = 'Loans';
        if (subTitleEl) subTitleEl.textContent = 'Choose a loan';
      } else if (view === 'process' && activeSelectedLoan) {
        if (titleEl) titleEl.textContent = activeSelectedLoan.title;
        if (subTitleEl) subTitleEl.textContent = `Up to ETB ${(activeSelectedLoan.maxLimit / 1000000).toFixed(1)}M`;
      } else if (view === 'success') {
        if (titleEl) titleEl.textContent = 'Application Received';
        if (subTitleEl) subTitleEl.textContent = 'Reference saved';
      }

      if (scrollBody) scrollBody.scrollTop = 0;
    }

    function selectLoanProduct(loanId) {
      const product = SACCO_LOAN_PRODUCTS.find(p => p.id === loanId);
      if (!product) return;
      activeSelectedLoan = product;
      activeLoanSelectedMonths = product.defaultMonths;
      activeLoanSelectedAmount = product.defaultAmount;

      const catEl = document.getElementById('activeLoanCategory');
      const docCollateralText = document.getElementById('docCollateralText');

      if (catEl) catEl.textContent = product.category;
      if (docCollateralText) docCollateralText.textContent = product.collateral;

      // Setup Slider
      const slider = document.getElementById('loanAmtSlider');
      if (slider) {
        slider.min = 50000;
        slider.max = product.maxLimit;
        slider.step = 25000;
        slider.value = activeLoanSelectedAmount;
      }

      // Setup Tenure Pills (Apple Segmented Bar)
      const tenureContainer = document.getElementById('loanTenurePillsContainer');
      if (tenureContainer) {
        tenureContainer.innerHTML = product.tenures.map(m => `
      <button type="button" class="vx-seg-btn ${m === activeLoanSelectedMonths ? 'active' : ''}" data-m="${m}" onclick="selectLoanTenureMonths(${m})">${m}<small>mo</small></button>
    `).join('');
      }

      updateLiveLoanCalculation();
      showLoanCatalogView('process');
    }

    function backToLoanCatalog() {
      showLoanCatalogView('catalog');
    }

    function stepLoanAmount(delta) {
      if (!activeSelectedLoan) return;
      let newAmt = activeLoanSelectedAmount + delta;
      newAmt = Math.max(50000, Math.min(activeSelectedLoan.maxLimit, newAmt));
      activeLoanSelectedAmount = newAmt;
      const slider = document.getElementById('loanAmtSlider');
      if (slider) slider.value = newAmt;
      updateLiveLoanCalculation();
    }

    function onLoanSliderChange(val) {
      activeLoanSelectedAmount = parseInt(val, 10);
      updateLiveLoanCalculation();
    }

    function selectLoanTenureMonths(m) {
      activeLoanSelectedMonths = m;
      const btns = document.querySelectorAll('.vx-seg-btn');
      btns.forEach(b => {
        b.classList.toggle('active', Number(b.dataset.m) === m);
      });
      updateLiveLoanCalculation();
    }

    function updateLiveLoanCalculation() {
      if (!activeSelectedLoan) return;
      const P = activeLoanSelectedAmount;
      const annualRate = activeSelectedLoan.rate;
      const n = activeLoanSelectedMonths;

      // Monthly Amortization Formula: EMI = P * r * (1+r)^n / ((1+r)^n - 1)
      const r = (annualRate / 100) / 12;
      const factor = Math.pow(1 + r, n);
      const emi = (P * r * factor) / (factor - 1);
      const totalPayment = emi * n;

      const amtDisplay = document.getElementById('loanAmtDisplay');
      const emiVal = document.getElementById('calcEmiVal');
      const rateLabel = document.getElementById('calcRateLabel');
      const totalPaymentEl = document.getElementById('calcTotalPayment');

      if (amtDisplay) amtDisplay.innerHTML = `<small>ETB</small> ${P.toLocaleString()}`;
      if (emiVal) emiVal.innerHTML = `<small>ETB</small> ${Math.round(emi).toLocaleString()} <small>/ mo</small>`;
      if (rateLabel) rateLabel.textContent = `${annualRate.toFixed(1)}% p.a.`;
      if (totalPaymentEl) totalPaymentEl.textContent = `ETB ${Math.round(totalPayment).toLocaleString()}`;
    }

    function submitOfficialLoanApp() {
      if (!activeSelectedLoan) return;
      const refNum = 'VTX-LN-2026-' + Math.floor(1000 + Math.random() * 9000);

      const refEl = document.getElementById('succLoanRef');
      const nameEl = document.getElementById('succLoanName');
      const amtEl = document.getElementById('succLoanAmt');
      const emiEl = document.getElementById('succLoanEmi');

      if (refEl) refEl.textContent = refNum;
      if (nameEl) nameEl.textContent = activeSelectedLoan.title;
      if (amtEl) amtEl.textContent = `ETB ${activeLoanSelectedAmount.toLocaleString()}`;

      const r = (activeSelectedLoan.rate / 100) / 12;
      const factor = Math.pow(1 + r, activeLoanSelectedMonths);
      const emi = (activeLoanSelectedAmount * r * factor) / (factor - 1);
      if (emiEl) emiEl.textContent = `ETB ${Math.round(emi).toLocaleString()} / mo (${activeLoanSelectedMonths} Mo)`;

      try {
        if (typeof MOBILE_USER_LOANS !== 'undefined') {
          MOBILE_USER_LOANS.unshift({
            id: refNum,
            purpose: activeSelectedLoan.title,
            loaned: activeLoanSelectedAmount,
            paid: 0,
            overdue: 0,
            dueDate: null,
            status: 'Pending Review'
          });
          if (typeof renderMobileLoansList === 'function') renderMobileLoansList();
        }
        if (appState?.dashboard?.transactions) {
          appState.dashboard.transactions.unshift({
            id: refNum,
            title: `Loan Request: ${activeSelectedLoan.title}`,
            sub: 'Pending Credit Committee',
            amt: activeLoanSelectedAmount,
            date: 'Just now',
            type: 'loan'
          });
          if (typeof refreshDashboardBalances === 'function') refreshDashboardBalances();
        }
        if (typeof pushMobileNotification === 'function') {
          pushMobileNotification('Loan Request Sent', `Your ${activeSelectedLoan.title} request (ETB ${activeLoanSelectedAmount.toLocaleString()}) was sent and will be reviewed.`);
        }
      } catch (e) {}

      showLoanCatalogView('success');
      if (typeof showToast === 'function') {
        showToast(`Loan request ${refNum} sent for review.`);
      }
    }

    // --------------------------------------------------------
    // RETURNING MEMBER ACTIONS
    // --------------------------------------------------------
    function openMemberLoginSheet() {
      if (!appState.member.fullName) {
        appState.member.fullName = 'Selam Tesfaye';
        appState.member.memberNumber = 'VTX0018841';
      }
      const nameEl = document.getElementById('loginName');
      if (nameEl) nameEl.textContent = appState.member.fullName;
      const tagEl = document.getElementById('loginTag');
      if (tagEl) tagEl.textContent = 'Member # ' + (appState.member.memberNumber || 'VTX0018841');
      const passEl = document.getElementById('loginPass');
      if (passEl) passEl.value = '';
      const errEl = document.getElementById('loginErr');
      if (errEl) errEl.classList.remove('show');

      openStepSheet('stepLogin');
    }

    // Alias for button click
    function openMemberLoginScreen() {
      openMemberLoginSheet();
    }


    // ====================================================================
    // BIOMETRIC TOUCH ID / FINGERPRINT UNLOCK LOGIC
    // ====================================================================
    function triggerFingerprintAuth() {
      const modal = document.getElementById('modalBiometricPrompt');
      const stage = document.getElementById('bioScannerStage');
      const status = document.getElementById('bioStatusMsg');
      const checkIcon = document.getElementById('bioSuccessCheck');
      const fpIcon = document.getElementById('bioFpIcon');
      const nameEl = document.getElementById('bioUserName');

      if (appState.member && appState.member.fullName && nameEl) {
        nameEl.textContent = appState.member.fullName;
      }

      if (!modal) return;
      modal.classList.add('active');

      // Reset to initial scanning state
      stage.className = 'bio-scanner-stage scanning';
      status.className = 'bio-status-msg';
      status.textContent = 'Touch the sensor';
      if (checkIcon) checkIcon.style.display = 'none';
      if (fpIcon) fpIcon.style.display = 'block';

      // Simulate Touch ID biometric verification
      setTimeout(() => {
        stage.className = 'bio-scanner-stage success';
        status.className = 'bio-status-msg success';
        status.textContent = 'Verified';
        if (checkIcon) checkIcon.style.display = 'block';
        if (fpIcon) fpIcon.style.display = 'none';

        setTimeout(() => {
          closeFingerprintAuth();
          showToast('Biometric unlock successful · Welcome back!');
          openDashboardSheet();
        }, 220);
      }, 280);
    }

    function closeFingerprintAuth() {
      const modal = document.getElementById('modalBiometricPrompt');
      if (modal) modal.classList.remove('active');
    }

    function authReturningMember() {
      const pw = document.getElementById('loginPass').value.trim();
      const err = document.getElementById('loginErr');
      if (pw.length < 3) {
        err.classList.add('show');
        return;
      }
      err.classList.remove('show');
      openDashboardSheet();
    }

    // ========================================================
    // VERTEX SACCO DASHBOARD CONTROLLER & LOGIC
    // ========================================================

    // ====================================================================
    // SACCO ADVERTISING CAROUSEL SLIDE ANIMATION CONTROLLER
    // ====================================================================
    let currentAdSlide = 0;
    let adSlideTimer = null;
    const totalAdSlides = 3;

    function initAdCarousel() {
      const track = document.getElementById('saccoAdTrack');
      const carousel = document.getElementById('saccoAdCarousel');
      if (!track || !carousel) return;

      goToAdSlide(0);
      startAdAutoSlide();

      carousel.onmouseenter = stopAdAutoSlide;
      carousel.onmouseleave = startAdAutoSlide;

      let touchStartX = 0;
      carousel.ontouchstart = (e) => {
        stopAdAutoSlide();
        touchStartX = e.touches[0].clientX;
      };
      carousel.ontouchend = (e) => {
        const touchEndX = e.changedTouches[0].clientX;
        const diff = touchStartX - touchEndX;
        if (Math.abs(diff) > 35) {
          if (diff > 0) nextAdSlide();
          else prevAdSlide();
        }
        startAdAutoSlide();
      };
    }

    function startAdAutoSlide() {
      stopAdAutoSlide();
      adSlideTimer = setInterval(() => {
        nextAdSlide();
      }, 4200);
    }

    function stopAdAutoSlide() {
      if (adSlideTimer) {
        clearInterval(adSlideTimer);
        adSlideTimer = null;
      }
    }

    function goToAdSlide(index) {
      currentAdSlide = (index + totalAdSlides) % totalAdSlides;
      const track = document.getElementById('saccoAdTrack');
      if (track) {
        track.style.transform = `translateX(-${currentAdSlide * 100}%)`;
      }
      const dots = document.querySelectorAll('.ad-page-dot');
      dots.forEach((dot, idx) => {
        dot.classList.toggle('active', idx === currentAdSlide);
      });
    }

    function nextAdSlide() {
      goToAdSlide(currentAdSlide + 1);
    }

    function prevAdSlide() {
      goToAdSlide(currentAdSlide - 1);
    }

    /* v13 · hero account number: masked on card, full number only via copy */
    function heroAcctFull() {
      const m = (appState && appState.member) || {};
      return m.memberNumber || 'VTX0018841';
    }
    function refreshHeroAcct() {
      const full = heroAcctFull();
      const num = document.getElementById('dashHeroAcctNum');
      const lbl = document.getElementById('dashHeroAcctLbl');
      if (num) num.textContent = full.slice(0, 3) + ' ••••• ' + full.slice(-4);
      const onShares = document.getElementById('heroTabShares') && document.getElementById('heroTabShares').classList.contains('active');
      if (lbl) lbl.textContent = onShares ? 'SHR' : 'A/C';
    }
    function copyHeroAccount(ev) {
      if (ev) ev.stopPropagation();
      const full = heroAcctFull();
      const btn = document.getElementById('dashHeroAcct');
      const done = () => {
        if (btn) { btn.classList.add('copied'); setTimeout(() => btn.classList.remove('copied'), 1600); }
        if (typeof showToast === 'function') showToast('Account number copied');
      };
      const fallback = () => {
        const ta = document.createElement('textarea');
        ta.value = full; ta.setAttribute('readonly', '');
        ta.style.cssText = 'position:fixed;opacity:0;top:0;left:0';
        document.body.appendChild(ta); ta.select();
        try { document.execCommand('copy'); } catch (e) { }
        document.body.removeChild(ta); done();
      };
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(full).then(done, fallback);
      } else fallback();
    }

    function openDashboardSheet() {
      setTimeout(initAdCarousel, 300);
      const m = appState.member;
      if (!m.fullName) {
        m.fullName = 'Selam Tesfaye Kebede';
        m.memberNumber = 'VTX0018841';
        m.phone = '+251 91 122 3344';
        m.nomineeName = 'Dawit Tesfaye';
        m.nomineeRel = 'Spouse';
        m.monthlySavings = m.monthlySavings || 1000;
        m.shares = m.shares || 1;
      }

      // Sync initial financial balances if first open
      if (!appState.dashboard.initialized) {
        appState.dashboard.savingsBalance = m.monthlySavings || 1000;
        appState.dashboard.sharesCount = m.shares || 1;
        appState.dashboard.initialized = true;
      }

      // Update Top Bar & Profile
      const firstName = m.fullName.trim().split(' ')[0] || 'Member';
      const initial = firstName.charAt(0).toUpperCase();
      const hour = new Date().getHours();
      let greetingTime = 'Hello';
      if (hour < 12) greetingTime = 'Good morning';
      else if (hour < 18) greetingTime = 'Good afternoon';
      else greetingTime = 'Good evening';

      const gTimeEl = document.getElementById('dashGreetingTime');
      if (gTimeEl) gTimeEl.textContent = greetingTime;

      const gNameEl = document.getElementById('dashGreetingName');
      if (gNameEl) gNameEl.textContent = firstName;

      const initEl = document.getElementById('dashAvatarInitial');
      if (initEl) initEl.textContent = initial;

      const memNumEl = document.getElementById('dashMemberNumber');
      if (memNumEl) memNumEl.textContent = m.memberNumber || 'VTX0018841';

      // Profile Tab details
      const pName = document.getElementById('profName');
      if (pName) pName.textContent = m.fullName;
      const pInit = document.getElementById('profAvatarInitial');
      if (pInit) pInit.textContent = initial;
      const pNum = document.getElementById('profMemberId');
      if (pNum) pNum.textContent = m.memberNumber || 'VTX0018841';
      const pPhone = document.getElementById('profPhone');
      if (pPhone) pPhone.textContent = m.phone || '+251 91 122 3344';
      const pNom = document.getElementById('profNominee');
      if (pNom) pNom.textContent = `${m.nomineeName || 'Dawit Tesfaye'} (${m.nomineeRel || 'Spouse'})`;

      // Update Hero Card & Borrowing Power
      refreshDashboardBalances();

      // Reset to Home View Tab
      switchDashTab('home');

      // Open the Dashboard Step Sheet
      openStepSheet('stepDashboard');

      // Smooth scroll to top of dashboard content
      const scrollContainer = document.getElementById('dashMainScroll');
      if (scrollContainer) scrollContainer.scrollTop = 0;
      const appEl = document.querySelector('.sacco-dashboard-app');
      if (appEl) appEl.classList.remove('non-home');
    }

    function refreshDashboardBalances() {
      const d = appState.dashboard;
      const m = appState.member;

      // 3x Savings Borrowing Multiplier
      d.loanLimit = Math.max(3000, d.savingsBalance * 3);

      // Hero Card Display
      const heroBalEl = document.getElementById('dashHeroBalance');
      const heroLabelEl = document.getElementById('dashHeroLabel');
      const heroSubEl = document.getElementById('dashHeroSubText');
      const heroTabSav = document.getElementById('heroTabSavings');
      const heroTabShr = document.getElementById('heroTabShares');

      if (d.activeHeroCard === 'savings') {
        if (heroTabSav) heroTabSav.classList.add('active');
        if (heroTabShr) heroTabShr.classList.remove('active');
        if (heroLabelEl) heroLabelEl.textContent = 'Savings Balance';
        if (heroBalEl) {
          heroBalEl.textContent = d.isBalanceHidden ? 'ETB ••••••' : `ETB ${d.savingsBalance.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
        }
        if (heroSubEl) heroSubEl.textContent = `Next auto-deposit · Dec 5`;
        const heroStatusPill = document.getElementById('dashHeroStatusPill');
        const heroMaskedNum = document.getElementById('dashHeroMaskedNum');
        if (heroStatusPill) heroStatusPill.textContent = 'Active Member · 8.5% p.a.';
        if (heroMaskedNum) heroMaskedNum.textContent = 'SAV •••• ' + (m && m.memberNumber ? m.memberNumber.slice(-4) : '8841');
        refreshHeroAcct();
      } else {
        if (heroTabSav) heroTabSav.classList.remove('active');
        if (heroTabShr) heroTabShr.classList.add('active');
        if (heroLabelEl) heroLabelEl.textContent = 'Share Equity';
        const totalVal = d.sharesCount * d.sharePrice;
        if (heroBalEl) {
          heroBalEl.textContent = d.isBalanceHidden ? 'ETB ••••••' : `${d.sharesCount} Share${d.sharesCount===1?'':'s'} · ETB ${totalVal.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
        }
        if (heroSubEl) heroSubEl.textContent = `${d.sharesCount} Share${d.sharesCount===1?'':'s'} · 12% Div`;
        const heroStatusPill = document.getElementById('dashHeroStatusPill');
        const heroMaskedNum = document.getElementById('dashHeroMaskedNum');
        if (heroStatusPill) heroStatusPill.textContent = 'Cooperative Equity · 12% Div.';
        if (heroMaskedNum) heroMaskedNum.textContent = 'SHR •••• ' + (m && m.memberNumber ? m.memberNumber.slice(-4) : '8841');
        refreshHeroAcct();
      }

      // SACCO Loan Card & Hub
      const loanLimitEl = document.getElementById('dashLoanLimit');
      if (loanLimitEl) {
        loanLimitEl.textContent = `ETB ${d.loanLimit.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
      }
      const loanTabLim = document.getElementById('loanTabLimit');
      if (loanTabLim) {
        loanTabLim.textContent = `ETB ${d.loanLimit.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
      }
      const calcMaxLim = document.getElementById('calcMaxLimit');
      if (calcMaxLim) {
        calcMaxLim.textContent = `ETB ${d.loanLimit.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} (3x Savings)`;
      }

      // Accounts Tab
      const accSav = document.getElementById('accSavingsVal');
      if (accSav) accSav.textContent = `ETB ${d.savingsBalance.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
      const accPledge = document.getElementById('accMonthlyPledge');
      if (accPledge) accPledge.textContent = `ETB ${(m.monthlySavings || 1000).toLocaleString()} / mo`;
      const accShr = document.getElementById('accSharesVal');
      if (accShr) accShr.textContent = `${d.sharesCount} Share${d.sharesCount===1?'':'s'} · ETB ${(d.sharesCount * d.sharePrice).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

      // Modals Info Sync
      const guarLim = document.getElementById('guarLimit');
      if (guarLim) guarLim.textContent = `ETB ${d.savingsBalance.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
      const divShares = document.getElementById('divSharesCount');
      if (divShares) divShares.textContent = `${d.sharesCount} Share${d.sharesCount===1?'':'s'} (ETB ${(d.sharesCount * 1000).toLocaleString()})`;
      const divPayout = document.getElementById('divPayoutAmt');
      if (divPayout) divPayout.textContent = `ETB ${(d.sharesCount * 1000 * 0.12).toFixed(2)} / year`;

      // Passbook Modal
      const pbName = document.getElementById('pbName');
      if (pbName) pbName.textContent = m.fullName;
      const pbNum = document.getElementById('pbNum');
      if (pbNum) pbNum.textContent = m.memberNumber || 'VTX0018841';

      // Render Activity List
      renderDashboardTransactions();
    }

    function switchHeroCard(type) {
      appState.dashboard.activeHeroCard = type;
      refreshDashboardBalances();
    }

    function toggleBalancePrivacy() {
      appState.dashboard.isBalanceHidden = !appState.dashboard.isBalanceHidden;
      const eyeOpen = document.getElementById('eyeIconOpen');
      const eyeClosed = document.getElementById('eyeIconClosed');
      if (eyeOpen && eyeClosed) {
        eyeOpen.style.display = appState.dashboard.isBalanceHidden ? 'none' : 'block';
        eyeClosed.style.display = appState.dashboard.isBalanceHidden ? 'block' : 'none';
      }
      refreshDashboardBalances();
    }

    // --------------------------------------------------------
    // BOTTOM DOCK NAVIGATION (HOME, ACCOUNTS, LOANS, PROFILE)
    // --------------------------------------------------------
    function switchDashTab(tabId) {
      appState.dashboard.activeTab = tabId;
      const tabs = ['home', 'accounts', 'loans', 'profile'];
      tabs.forEach(t => {
        const pane = document.getElementById('dashTab' + t.charAt(0).toUpperCase() + t.slice(1));
        const btn = document.getElementById('dockBtn' + t.charAt(0).toUpperCase() + t.slice(1));
        if (pane) pane.hidden = (t !== tabId);
        if (btn) btn.classList.toggle('active', t === tabId);
      });
      const scrollContainer = document.getElementById('dashMainScroll');
      if (scrollContainer) scrollContainer.scrollTop = 0;
      const appEl = document.querySelector('.sacco-dashboard-app');
      if (appEl) appEl.classList.toggle('non-home', tabId !== 'home');

      // Manage advertising slider timer based on active tab
      if (tabId === 'home') {
        startAdAutoSlide();
      } else {
        stopAdAutoSlide();
      }
    }

    // --------------------------------------------------------
    // TRANSACTIONS RENDER & RECEIPTS
    // --------------------------------------------------------
    let currentTxFilter = 'all';

    function filterTransactions(cat) {
      currentTxFilter = cat;
      const chips = ['all', 'savings', 'shares', 'loans'];
      chips.forEach(c => {
        const el = document.getElementById('filter' + c.charAt(0).toUpperCase() + c.slice(1));
        if (el) el.classList.toggle('active', c === cat);
      });
      renderDashboardTransactions();
    }

    function renderDashboardTransactions() {
      const container = document.getElementById('dashTxList');
      if (!container) return;

      const txs = appState.dashboard.transactions;
      const filtered = currentTxFilter === 'all' ? txs : txs.filter(t => t.category === currentTxFilter);

      if (filtered.length === 0) {
        container.innerHTML = `<div style="text-align:center;padding:16px;font-size:11px;color:var(--ink-sub)">No transactions found under this category.</div>`;
        return;
      }

      container.innerHTML = filtered.map(tx => {
        const isPos = tx.positive;
        const sign = isPos ? '+' : '-';
        const colorClass = isPos ? 'positive' : 'neutral';
        let iconClass = 'deposit';
        let iconSvg = 'check';
        if (tx.category === 'shares') {
          iconClass = 'shares';
          iconSvg = 'clock';
        } else if (tx.category === 'fee') {
          iconClass = 'fee';
          iconSvg = 'card';
        } else if (tx.category === 'loans') {
          iconClass = 'loan';
          iconSvg = 'bolt';
        }

        return `
      <div class="sacco-tx-row" onclick="openTxReceipt('${tx.id}')">
        <div class="sacco-tx-left">
          <div class="sacco-tx-icon ${iconClass}">
            ${VXI.icon(iconSvg,13)}
          </div>
          <div class="sacco-tx-meta">
            <span class="sacco-tx-title">${tx.title}</span>
            <span class="sacco-tx-sub">${tx.time}</span>
          </div>
        </div>
        <div class="sacco-tx-right">
          <span class="sacco-tx-amt ${colorClass}">${sign} ETB ${tx.amount.toLocaleString()}</span>
        </div>
      </div>
    `;
      }).join('');
    }

    function openTxReceipt(txId) {
      const tx = appState.dashboard.transactions.find(t => t.id === txId);
      if (!tx) return;

      const sign = tx.positive ? '+' : '-';
      document.getElementById('recAmt').textContent = `${sign} ETB ${tx.amount.toLocaleString()}.00`;
      document.getElementById('recTitle').textContent = tx.title;
      document.getElementById('recId').textContent = tx.id;
      document.getElementById('recMethod').textContent = tx.method;
      document.getElementById('recRef').textContent = tx.ref;
      document.getElementById('recTime').textContent = window.receiptWhen ? window.receiptWhen(tx) : tx.time;
      document.getElementById('recAccount').textContent = tx.account;

      const modal = document.getElementById('modalReceipt');
      if (modal) modal.classList.add('active');
    }

    function closeTxReceipt() {
      const modal = document.getElementById('modalReceipt');
      if (modal) modal.classList.remove('active');
    }

    // --------------------------------------------------------
    // DEPOSIT MODAL ACTIONS (TELEBIRR / CBE)
    // --------------------------------------------------------

    // --------------------------------------------------------
    // QR SCANNER CONTROLLER (Scan & Pay)
    // --------------------------------------------------------
    function openScanModal() {
      const modal = document.getElementById('modalScan');
      if (modal) modal.classList.add('active');
    }

    function closeScanModal() {
      const modal = document.getElementById('modalScan');
      if (modal) modal.classList.remove('active');
    }

    function simulateQRScan() {
      closeScanModal();
      showToast('QR Code Verified: Telebirr Merchant #8820');
      setTimeout(() => {
        openDepositModal('savings');
      }, 400);
    }

    function openDepositModal(target = 'savings') {
      renderCustomDepositTargets();
      selectDepositTarget(target);
      const amtIn = document.getElementById('customDepositAmt');
      if (amtIn) amtIn.value = '';
      appState.dashboard.depositAmt = 0;
      document.querySelectorAll('#modalDeposit .sacco-amt-chip').forEach(c => c.classList.remove('active'));
      updateDepositButtonText();
      const modal = document.getElementById('modalDeposit');
      if (modal) modal.classList.add('active');
      setTimeout(() => { if (amtIn) amtIn.focus(); }, 350);
    }

    function renderCustomDepositTargets() {
      const tSav = document.getElementById('depTargetSavings');
      const grid = tSav?.parentElement;
      if (!grid) return;
      grid.querySelectorAll('.custom-dep-target').forEach(el => el.remove());
      if (typeof CUSTOM_SAVING_ACCOUNTS === 'undefined' || !CUSTOM_SAVING_ACCOUNTS.length) return;
      CUSTOM_SAVING_ACCOUNTS.forEach(acc => {
        const div = document.createElement('div');
        div.className = tSav.className + ' custom-dep-target';
        div.id = 'depTarget_' + acc.id;
        div.setAttribute('onclick', `selectDepositTarget('${acc.id}')`);
        const shortName = acc.name.replace(/\s+Savings$/i, '').trim();
        const shortRate = (acc.rate || '9.5%').replace(/\s*p\.a\..*/i, '').trim();
        div.innerHTML = `<div class="vx-t-name">${shortName}</div><div class="vx-t-rate">${parseFloat(shortRate)}%</div>`;
        grid.appendChild(div);
      });
    }

    function closeDepositModal() {
      const modal = document.getElementById('modalDeposit');
      if (modal) modal.classList.remove('active');
    }

    function selectDepositTarget(target) {
      appState.dashboard.depositTarget = target;
      const tSav = document.getElementById('depTargetSavings');
      const tShr = document.getElementById('depTargetShares');
      if (tSav) tSav.classList.toggle('active', target === 'savings');
      if (tShr) tShr.classList.toggle('active', target === 'shares');
      document.querySelectorAll('.custom-dep-target').forEach(el => {
        el.classList.toggle('active', el.id === 'depTarget_' + target);
      });
      updateDepositButtonText();
    }

    function setDepositChip(val, el) {
      appState.dashboard.depositAmt = val;
      const chips = document.querySelectorAll('.sacco-amt-chip');
      chips.forEach(c => c.classList.remove('active'));
      if (el) el.classList.add('active');
      const input = document.getElementById('customDepositAmt');
      if (input) input.value = val;
      updateDepositButtonText();
    }

    function updateDepositButtonText() {
      const input = document.getElementById('customDepositAmt');
      const val = input ? parseInt(input.value) || 0 : 0;
      const btnText = document.getElementById('btnDepositText');
      const targetLabel = appState.dashboard.depositTarget === 'savings' ? 'Savings' : 'Shares';
      if (btnText) btnText.textContent = val ? `Deposit ETB ${val.toLocaleString()}` : 'Enter amount';
    }

    const customAmtInput = document.getElementById('customDepositAmt');
    if (customAmtInput) {
      customAmtInput.addEventListener('input', updateDepositButtonText);
    }

    const selectedGateways = {
      reg: { name: 'Telebirr SuperApp', prefix: 'TB' },
      deposit: { name: 'Telebirr SuperApp', prefix: 'TB' },
      loan: { name: 'Telebirr SuperApp', prefix: 'TB' }
    };

    function selectPaymentGateway(context, name, prefix, btnEl) {
      selectedGateways[context] = { name, prefix };
      const gridId = context === 'reg' ? 'regGatewayGrid' : (context === 'deposit' ? 'depositGatewayGrid' : 'loanGatewayGrid');
      const grid = document.getElementById(gridId);
      if (grid) {
        grid.querySelectorAll('.gateway-opt').forEach(b => b.classList.remove('active'));
      }
      if (btnEl) btnEl.classList.add('active');
      if (context === 'loan') {
        const f = document.getElementById('loanPayoutAcc');
        if (f) {
          f.value = '';
          f.placeholder = prefix === 'CB' ? 'CBE account number' : name.split(' ')[0] === 'CBE' ? 'CBE Birr phone number' : 'Telebirr phone number';
          f.setAttribute('aria-label', f.placeholder);
          document.getElementById('loanPayoutErr').textContent = '';
        }
      }
      if (context === 'reg') {
        const isChapa = prefix === 'CH' || name === 'Chapa';
        const bankCard = document.getElementById('bankPayInfoCard');
        const ftBox = document.getElementById('regFtInputBox');
        const chapaWrap = document.getElementById('chapaProgressWrap');
        const btnTxt = document.getElementById('btnPayAndActivateText');
        if (bankCard) bankCard.hidden = isChapa;
        if (ftBox) ftBox.hidden = isChapa;
        if (chapaWrap) chapaWrap.hidden = !isChapa;
        if (btnTxt) btnTxt.textContent = isChapa ? 'Pay with Chapa' : 'Verify FT & Continue';
        if (!isChapa && typeof VERTEX_BANK_ACCOUNTS !== 'undefined') {
          const info = VERTEX_BANK_ACCOUNTS[prefix] || { name, acc: '1000482910384' };
          const bName = document.getElementById('bankPayName');
          const bAcc = document.getElementById('bankPayAccNum');
          const tot = document.getElementById('payRevTotal');
          const badge = document.getElementById('bankPayAmountBadge');
          if (bName) bName.textContent = info.name;
          if (bAcc) bAcc.textContent = info.acc;
          if (badge && tot) badge.textContent = tot.textContent;
        }
      }
      if (context === 'deposit') {
        const isChapa = prefix === 'CH' || name === 'Chapa';
        const bankCard = document.getElementById('depBankInfoCard');
        const ftBox = document.getElementById('depFtBox');
        const chapaWrap = document.getElementById('depChapaWrap');
        if (bankCard) bankCard.hidden = isChapa;
        if (ftBox) ftBox.hidden = isChapa;
        if (chapaWrap) chapaWrap.hidden = !isChapa;
        if (!isChapa && typeof VERTEX_BANK_ACCOUNTS !== 'undefined') {
          const info = VERTEX_BANK_ACCOUNTS[prefix] || { name, acc: '1000482910384' };
          const bName = document.getElementById('depBankName');
          const bAcc = document.getElementById('depBankAccNum');
          if (bName) bName.textContent = info.name;
          if (bAcc) bAcc.textContent = info.acc;
        }
      }
      if (context === 'loan') {
        const lbl = document.getElementById('btnDisburseLoanText');
        if (lbl) lbl.textContent = `Disburse to ${name}`;
      }
    }

    function copyDepBankAcc() {
      const el = document.getElementById('depBankAccNum');
      const btn = document.getElementById('btnCopyDepAcc');
      if (el && navigator.clipboard) navigator.clipboard.writeText(el.textContent.trim()).catch(() => { });
      if (btn) { btn.classList.add('copied'); setTimeout(() => { btn.classList.remove('copied'); }, 1400); }
    }

    function executeDeposit() {
      const _ai = document.getElementById('customDepositAmt');
      if (!_ai || !(parseInt(_ai.value) > 0)) { if (_ai) _ai.focus(); return; }
      const gw = selectedGateways.deposit || { name: 'Telebirr SuperApp', prefix: 'TB' };
      const isChapa = gw.prefix === 'CH' || gw.name === 'Chapa';
      if (!isChapa) {
        const ftEl = document.getElementById('depFtInput');
        const ftErr = document.getElementById('depFtErr');
        if (!ftEl || ftEl.value.trim().length < 4) {
          if (ftErr) ftErr.classList.add('show');
          return;
        }
        if (ftErr) ftErr.classList.remove('show');
      } else {
        const bar = document.getElementById('depChapaBar');
        const st = document.getElementById('depChapaStatus');
        if (bar) bar.style.width = '100%';
        if (st) st.textContent = 'Chapa Payment Confirmed!';
      }
      const input = document.getElementById('customDepositAmt');
      const amt = Math.max(100, parseInt(input.value) || 0);
      const isSavings = (appState.dashboard.depositTarget === 'savings');

      const btn = document.getElementById('btnDoDeposit');
      if (btn) {
        btn.disabled = true;
        btn.innerHTML = `<span>Connecting to ${gw.name}...</span>`;
      }

      setTimeout(() => {
        if (isSavings) {
          appState.dashboard.savingsBalance += amt;
        } else {
          const addedShares = Math.floor(amt / 1000) || 1;
          appState.dashboard.sharesCount += addedShares;
        }

        const randomRef = gw.prefix + '-' + Math.floor(10000000 + Math.random() * 90000000);
        const newTx = {
          id: 'TXN-' + Math.floor(1000 + Math.random() * 9000),
          title: isSavings ? `Deposit to Compulsory Savings` : `Share Capital Top-Up (${Math.floor(amt / 1000) || 1} Shares)`,
          category: isSavings ? 'savings' : 'shares',
          account: isSavings ? 'Compulsory Savings' : 'Share Capital',
          amount: amt,
          time: 'Just now',
          method: gw.name,
          ref: randomRef,
          status: 'Completed',
          positive: true
        };
        appState.dashboard.transactions.unshift(newTx);

        if (btn) {
          btn.disabled = false;
          btn.innerHTML = `<span id="btnDepositText">Confirm &amp; Deposit</span>`;
        }

        closeDepositModal();
        refreshDashboardBalances();
        showToast(`Deposit of ETB ${amt.toLocaleString()} confirmed via ${gw.name}!`);
      }, 600);
    }

    // --------------------------------------------------------
    // INSTANT LOAN CALCULATOR ACTIONS
    // --------------------------------------------------------
    function openLoanModal() {
      const range = document.getElementById('loanRangeAmt');
      const limit = (appState && appState.dashboard && appState.dashboard.loanLimit) || 3000;
      if (range) {
        range.max = limit;
        range.min = 500;
        range.value = Math.min(1500, limit);
      }
      const maxLabel = document.getElementById('calcMaxLimit');
      if (maxLabel) {
        maxLabel.textContent = `${limit.toLocaleString()}`;
      }
      updateLoanCalc();
      const modal = document.getElementById('modalLoan');
      if (modal) modal.classList.add('active');
    }

    function closeLoanModal() {
      const modal = document.getElementById('modalLoan');
      if (modal) modal.classList.remove('active');
    }

    function setLoanDuration(months) {
      const rangeMonths = document.getElementById('loanRangeMonths');
      if (rangeMonths) rangeMonths.value = months;

      [1, 3, 6, 12].forEach(m => {
        const btn = document.getElementById('dur' + m);
        if (btn) btn.classList.toggle('active', m === months);
      });

      updateLoanCalc();
    }

    function updateLoanCalc() {
      const rangeAmt = document.getElementById('loanRangeAmt');
      const rangeMonths = document.getElementById('loanRangeMonths');
      if (!rangeAmt) return;

      const min = parseFloat(rangeAmt.min) || 500;
      const max = parseFloat(rangeAmt.max) || 3000;
      const amt = parseFloat(rangeAmt.value) || 1000;
      const months = rangeMonths ? (parseInt(rangeMonths.value) || 3) : 3;
      const maxLimit = (appState && appState.dashboard && appState.dashboard.loanLimit) || 3000;

      // 1. Synchronized liquid slider track fill (follows the thumb position perfectly)
      const pct = Math.max(0, Math.min(100, ((amt - min) / (max - min)) * 100));
      rangeAmt.style.setProperty('--range-pct', `${pct}%`);
      rangeAmt.style.background = `linear-gradient(to right, #53FE7A 0%, #53FE7A ${pct}%, rgba(255,255,255,.12) ${pct}%, rgba(255,255,255,.12) 100%)`;

      // 2. Hero amount pop animation
      const amtLabel = document.getElementById('calcAmtLabel');
      if (amtLabel) {
        amtLabel.textContent = `ETB ${amt.toLocaleString()}`;
        amtLabel.classList.remove('pop');
        void amtLabel.offsetWidth; // trigger reflow
        amtLabel.classList.add('pop');
      }

      // 3. Duration label and active button states
      const monthsLabel = document.getElementById('calcMonthsLabel');
      if (monthsLabel) {
        monthsLabel.textContent = `${months} Month${months > 1 ? 's' : ''}`;
      }
      [1, 3, 6, 12].forEach(m => {
        const btn = document.getElementById('dur' + m);
        if (btn) btn.classList.toggle('active', m === months);
      });

      // 4. Cooperative calculations (9.5% p.a. Fixed)
      const interest = Math.round(amt * 0.095 * (months / 12));
      const total = amt + interest;
      const monthly = Math.round(total / months);

      const monthlyInst = document.getElementById('calcMonthlyInst');
      if (monthlyInst) {
        monthlyInst.innerHTML = `ETB ${monthly.toLocaleString()} <span style="font-size:11px;font-weight:600;color:#808A81">/ mo</span>`;
      }

      const totalRepay = document.getElementById('calcTotalRepay');
      if (totalRepay) {
        totalRepay.textContent = `ETB ${total.toLocaleString()}`;
      }

      // 5. Synchronized capacity gauge bar & percentage
      const capPct = Math.min(100, Math.max(0, Math.round((amt / maxLimit) * 100)));
      const capFill = document.getElementById('calcCapFill');
      if (capFill) {
        capFill.style.width = `${capPct}%`;
      }
      const capPctText = document.getElementById('calcCapPct');
      if (capPctText) {
        capPctText.textContent = `${capPct}%`;
      }

      // 6. Update CTA button text
      const btn = document.getElementById('btnDisburseLoan');
      if (btn && !btn.disabled) {
        btn.innerHTML = `<span>Get ETB ${amt.toLocaleString()}</span><svg class="vi" width="14" height="14" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-chev-r"/></svg>`;
      }
    }

    function executeLoanDisbursement() {
      const rangeAmt = document.getElementById('loanRangeAmt');
      const amt = parseInt(rangeAmt.value) || 1000;
      const gw = selectedGateways.loan || { name: 'Telebirr SuperApp', prefix: 'TB' };
      const months = parseInt(document.getElementById('loanRangeMonths')?.value) || 3;
      const payoutAcc = document.getElementById('loanPayoutAcc').value;
      const dueOn = new Date(); dueOn.setMonth(dueOn.getMonth() + months);

      const btn = document.getElementById('btnDisburseLoan');
      if (btn) {
        btn.disabled = true;
        btn.innerHTML = `
      <svg class="spin-loader vi" width="14" height="14" style="animation:spin 0.8s linear infinite" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-spinner"/></svg>
      <span>Disbursing ETB ${amt.toLocaleString()} to ${gw.name}...</span>
    `;
      }

      setTimeout(() => {
        appState.dashboard.activeLoan += amt;
        appState.dashboard.savingsBalance += amt;

        const randomRef = 'LOAN-' + Math.floor(10000000 + Math.random() * 90000000);
        const newTx = {
          id: 'TXN-' + Math.floor(1000 + Math.random() * 9000),
          title: `Rapid Emergency SACCO Loan Disbursed`,
          category: 'loans',
          account: 'Compulsory Savings',
          amount: amt,
          time: 'Just now',
          method: gw.name + ' · ' + payoutAcc,
          ref: randomRef,
          status: 'Completed',
          positive: true
        };
        appState.dashboard.transactions.unshift(newTx);
        document.getElementById('loanPayoutAcc').value = '';

        // Update active loan card & add to My Loans list
        if (typeof MOBILE_USER_LOANS !== 'undefined') {
          MOBILE_USER_LOANS.unshift({
            id: 'LN-' + Math.floor(1000 + Math.random() * 9000),
            purpose: 'Instant Loan (' + gw.name + ')',
            loaned: amt,
            interest: Math.round(amt * 0.095 * (months / 12)),
            paid: 0,
            overdue: 0,
            dueDate: dueOn.toLocaleDateString('en-CA'),
            status: 'Active'
          });
          if (typeof renderMobileLoansList === 'function') renderMobileLoansList();
          if (typeof pushMobileNotification === 'function') {
            pushMobileNotification('Loan Disbursed', `ETB ${amt.toLocaleString()} was sent to ${gw.name} ${payoutAcc}.`);
          }
        }
        const activeTitle = document.getElementById('activeLoanStatusTitle');
        const activeSub = document.getElementById('activeLoanStatusSub');
        if (activeTitle) activeTitle.textContent = `Active Loan: ETB ${appState.dashboard.activeLoan.toLocaleString()}`;
        if (activeSub) activeSub.textContent = `Next installment due ${dueOn.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' })} · Rate: 9.5% p.a.`;

        if (btn) {
          btn.disabled = false;
          btn.innerHTML = `<span id="btnDisburseLoanText">Disburse to ${gw.name}</span><svg class="vi" width="14" height="14" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-chev-r"/></svg>`;
        }

        closeLoanModal();
        refreshDashboardBalances();
        showToast(`Instant Loan of ETB ${amt.toLocaleString()} sent to ${payoutAcc}!`);
      }, 700);
    }

    // FAYDA OTP
    function sendFaydaOtp() {
      let val = document.getElementById('fanInput').value.replace(/\D/g, '');
      const err = document.getElementById('fanErr');
      if (!val) {
        val = '8841202699184421';
        document.getElementById('fanInput').value = '8841 2026 9918 4421';
      }
      if (val.length < 12) {
        err.classList.add('show');
        return;
      }
      err.classList.remove('show');
      document.getElementById('faydaSendAction').hidden = true;
      document.getElementById('faydaOtpFields').hidden = false;
      const f1 = document.getElementById('f1');
      if (f1) f1.focus();
    }

    function verifyFaydaOtp() {
      const code = ['f1', 'f2', 'f3', 'f4', 'f5', 'f6'].map(id => document.getElementById(id).value).join('');
      const err = document.getElementById('faydaOtpErr');
      if (code.length < 4) {
        err.classList.add('show');
        return;
      }
      err.classList.remove('show');

      // Pre-fill official Fayda data
      appState.member.fullName = 'Selam Tesfaye Kebede';
      appState.member.phone = '0911223344';
      appState.member.gender = 'Female';
      appState.member.dob = '1994-03-15';

      const regName = document.getElementById('regName');
      if (regName) {
        regName.value = appState.member.fullName;
        regName.readOnly = true;
      }
      const gEl = document.getElementById('regGender');
      if (gEl) gEl.value = 'Female';
      const dEl = document.getElementById('regDob');
      if (dEl) dEl.value = '1994-03-15';

      openStepSheet('stepPersonal');
    }

    // PHONE OTP
    function sendPhoneOtp() {
      let ph = document.getElementById('phoneInput').value.trim();
      const err = document.getElementById('phoneErr');
      if (!ph) {
        ph = '0911 22 33 44';
        document.getElementById('phoneInput').value = ph;
      }
      const cleanPh = ph.replace(/[\s-]/g, '');
      if (!/^(\+251|0)?[79]\d{8}$/.test(cleanPh)) {
        err.classList.add('show');
        return;
      }
      err.classList.remove('show');
      appState.member.phone = ph;
      document.getElementById('phoneSendAction').hidden = true;
      document.getElementById('phoneOtpFields').hidden = false;
      const p1 = document.getElementById('p1');
      if (p1) p1.focus();
    }

    function verifyPhoneOtp() {
      const code = ['p1', 'p2', 'p3', 'p4', 'p5', 'p6'].map(id => document.getElementById(id).value).join('');
      const err = document.getElementById('phoneOtpErr');
      if (code.length < 4) {
        err.classList.add('show');
        return;
      }
      err.classList.remove('show');
      const regName = document.getElementById('regName');
      if (regName && appState.channel === 'fayda') {
        regName.value = appState.member.fullName || 'Selam Tesfaye Kebede';
        regName.readOnly = true;
        document.getElementById('regGender').value = 'Female';
        document.getElementById('regDob').value = '1994-03-15';
      } else if (regName) {
        regName.readOnly = false;
      }
      openStepSheet('stepPersonal');
    }

    // --------------------------------------------------------
    // FINAL STEP: PASSWORD
    // --------------------------------------------------------
    function savePasswordStep() {
      const p1 = document.getElementById('pass1').value;
      const p2 = document.getElementById('pass2').value;
      const e1 = document.getElementById('pass1Err');
      const e2 = document.getElementById('pass2Err');

      let ok = true;
      if (p1.length < 6) { e1.classList.add('show'); ok = false; } else e1.classList.remove('show');
      if (p1 !== p2) { e2.classList.add('show'); ok = false; } else e2.classList.remove('show');
      if (!ok) return;

      appState.member.password = p1;
      submitFinalRegistration();
    }

    // --------------------------------------------------------
    // STEP 4: PERSONAL
    // --------------------------------------------------------
    function savePersonalStep() {
      const name = document.getElementById('regName').value.trim();
      const err = document.getElementById('regNameErr');
      if (!name) { err.classList.add('show'); return; }
      err.classList.remove('show');

      appState.member.fullName = name;
      appState.member.gender = document.getElementById('regGender').value;
      appState.member.dob = document.getElementById('regDob').value || '1994-03-15';
      appState.member.occupation = document.getElementById('regOcc').value.trim();

      openStepSheet('stepAddress');
    }

    // --------------------------------------------------------
    // STEP 5: ADDRESS
    // --------------------------------------------------------
    function pickCity(name, el) {
      document.getElementById('cityGrid').querySelectorAll('.vx-chip').forEach(c => c.classList.remove('active'));
      el.classList.add('active');
      appState.member.city = name;
    }

    function saveAddressStep() {
      const sub = document.getElementById('regSubcity').value.trim();
      const nomName = document.getElementById('nomName').value.trim();
      const nomPhone = document.getElementById('nomPhone').value.trim();

      let ok = true;
      if (!sub) { document.getElementById('regSubcityErr').classList.add('show'); ok = false; } else document.getElementById('regSubcityErr').classList.remove('show');
      if (!nomName) { document.getElementById('nomNameErr').classList.add('show'); ok = false; } else document.getElementById('nomNameErr').classList.remove('show');
      if (nomPhone.replace(/\D/g, '').length < 9) {
        document.getElementById('nomPhoneErr').classList.add('show'); ok = false;
      } else {
        document.getElementById('nomPhoneErr').classList.remove('show');
      }
      if (!ok) return;

      appState.member.subcity = sub;
      appState.member.nomineeName = nomName;
      appState.member.nomineeRel = document.getElementById('nomRel').value;
      appState.member.nomineePhone = nomPhone;

      calcCBS();
      openStepSheet('stepShares');
    }

    // --------------------------------------------------------
    // STEP 6: SHARES & SAVINGS
    // --------------------------------------------------------
    function alterShares(delta) {
      let count = appState.member.shares + delta;
      if (count < 1) count = 1;
      if (count > 50) count = 50;
      appState.member.shares = count;
      document.getElementById('shareVal').textContent = count;
      calcCBS();
    }

    function pickSavings(val, el) {
      document.getElementById('savingsGrid').querySelectorAll('.vx-chip').forEach(c => c.classList.remove('active'));
      if (el) el.classList.add('active');
      const inp = document.getElementById('customSavingsInput');
      if (inp) inp.value = val;
      const err = document.getElementById('customSavingsErr');
      if (err) err.classList.remove('show');
      appState.member.monthlySavings = val;
      calcCBS();
    }

    function calcCBS() {
      const shares = Number(appState.member.shares || 1);
      const sAmt = shares * 1000;
      const regFee = 200;
      const saveAmt = Number(appState.member.monthlySavings ?? 1000);
      const total = sAmt + regFee + saveAmt;

      const elCount = document.getElementById('cbsSharesCount');
      const elShare = document.getElementById('cbsSharesAmount');
      const elSav = document.getElementById('cbsSavingsAmount');
      const elTot = document.getElementById('cbsGrandTotal');
      if (elCount) elCount.textContent = shares;
      if (elShare) elShare.textContent = 'ETB ' + sAmt.toLocaleString();
      if (elSav) elSav.textContent = 'ETB ' + saveAmt.toLocaleString();
      if (elTot) elTot.textContent = 'ETB ' + total.toLocaleString();
    }

    function saveSharesStep() {
      const m = appState.member;
      document.getElementById('revName').textContent = m.fullName || 'Selam Tesfaye';
      const total = (m.shares * 1000) + 200 + m.monthlySavings;
      document.getElementById('revPayable').textContent = 'ETB ' + total.toLocaleString();

      const sig = document.getElementById('sigInput');
      if (!sig.value) sig.value = m.fullName;

      openStepSheet('stepAuthorize');
    }

    // --------------------------------------------------------
    // STEP 7 & 8: AUTHORIZE → PAYMENT GATEWAY → PASSBOOK
    // --------------------------------------------------------
    function goToRegistrationPayment() {
      const sig = document.getElementById('sigInput').value.trim();
      const err = document.getElementById('sigErr');
      if (!sig) { err.classList.add('show'); return; }
      err.classList.remove('show');

      const m = appState.member;
      const total = ((m.shares || 1) * 1000) + 200 + (m.monthlySavings || 1000);
      const payName = document.getElementById('payRevName');
      const payTotal = document.getElementById('payRevTotal');
      const payAcc = document.getElementById('regPayAccount');
      if (payName) payName.textContent = m.fullName || 'Selam Tesfaye';
      if (payTotal) payTotal.textContent = 'ETB ' + total.toLocaleString();
      const badge = document.getElementById('bankPayAmountBadge');
      if (badge) badge.textContent = 'ETB ' + total.toLocaleString();
      if (payAcc) payAcc.value = '';

      openStepSheet('stepPayment');
    }

    const VERTEX_BANK_ACCOUNTS = {
      TB: { name: 'Telebirr SuperApp', acc: '0911 00 44 88 (Merchant)' },
      CBE: { name: 'CBE Birr Wallet', acc: '884410 (Shortcode)' },
      CB: { name: 'Commercial Bank of Ethiopia', acc: '1000482910384' },
      AW: { name: 'Awash International Bank', acc: '0132049182000' },
      AM: { name: 'Dashen Bank / Amole', acc: '5018293019284' },
      BOA: { name: 'Bank of Abyssinia', acc: '99182039481' },
      HB: { name: 'Hibret Bank', acc: '104092837461' },
      ZB: { name: 'Zemen Bank', acc: '103291048271' }
    };

    function copyBankPayAcc() {
      const el = document.getElementById('bankPayAccNum');
      const btn = document.getElementById('btnCopyBankAcc');
      if (el && navigator.clipboard) navigator.clipboard.writeText(el.textContent.trim()).catch(() => { });
      if (btn) { btn.classList.add('is-copied'); setTimeout(() => { btn.classList.remove('is-copied'); }, 1400); }
    }

    function processRegistrationPayment() {
      const gw = selectedGateways.reg || { name: 'Telebirr SuperApp', prefix: 'TB' };
      appState.member.payMethod = gw.name;
      appState.member.payRefPrefix = gw.prefix;

      const btn = document.getElementById('btnPayAndActivate');
      const btnTxt = document.getElementById('btnPayAndActivateText');

      if (gw.prefix === 'CH' || gw.name === 'Chapa') {
        const bar = document.getElementById('chapaProgressBar');
        const st = document.getElementById('chapaStatusText');
        if (btn) btn.disabled = true;
        
        if (btnTxt) btnTxt.textContent = 'Processing Chapa Payment...';
        if (st) st.textContent = 'Connecting to Chapa Gateway...';
        if (bar) bar.style.width = '35%';
        setTimeout(() => { if (bar) bar.style.width = '75%'; if (st) st.textContent = 'Confirming Instant Settlement...'; }, 350);
        setTimeout(() => {
          if (bar) bar.style.width = '100%';
          if (st) st.textContent = 'Payment Confirmed!';
          if (btn) btn.disabled = false;
          if (btnTxt) btnTxt.textContent = 'Pay with Chapa';
          vxPayReceipt();
        }, 900);
        return;
      }

      const accEl = document.getElementById('regPayAccount');
      const errEl = document.getElementById('regPayErr');
      const accVal = (accEl?.value || '').trim();
      if (accVal.length < 4) {
        if (errEl) errEl.classList.add('show');
        return;
      }
      if (errEl) errEl.classList.remove('show');

      if (btn) btn.disabled = true;
      if (btnTxt) btnTxt.textContent = `Verifying FT via ${gw.name}...`;
      

      setTimeout(() => {
        if (btn) btn.disabled = false;
        if (btnTxt) btnTxt.textContent = 'Verify FT & Continue';
        vxPayReceipt();
      }, 0);
    }

    function submitFinalRegistration() {
      const sig = document.getElementById('sigInput').value.trim();
      const err = document.getElementById('sigErr');
      if (!sig) { err.classList.add('show'); return; }
      err.classList.remove('show');

      const gwPrefix = appState.member.payRefPrefix || 'TB';
      const gwName = appState.member.payMethod || 'Telebirr SuperApp';

      const randomNum = Math.floor(1000 + Math.random() * 9000);
      appState.member.memberNumber = 'VTX001' + randomNum;
      appState.isRegistered = true;

      // Sync chosen amounts to dashboard
      appState.dashboard.savingsBalance = appState.member.monthlySavings || 1000;
      appState.dashboard.sharesCount = appState.member.shares || 1;
      appState.dashboard.loanLimit = appState.dashboard.savingsBalance * 3;
      appState.dashboard.initialized = true;

      // Add initial registered transactions matching member choices
      appState.dashboard.transactions = [
        {
          id: 'TXN-' + randomNum + '-01',
          title: 'Savings Deposit',
          category: 'savings',
          account: 'Compulsory Savings',
          amount: appState.member.monthlySavings || 1000,
          time: 'Just now',
          method: gwName,
          ref: gwPrefix + '-' + Math.floor(10000000 + Math.random() * 90000000),
          status: 'Completed',
          positive: true
        },
        {
          id: 'TXN-' + randomNum + '-02',
          title: `Cooperative Share Purchase (${appState.member.shares || 1} Share${(appState.member.shares || 1) > 1 ? 's' : ''})`,
          category: 'shares',
          account: 'Share Capital',
          amount: (appState.member.shares || 1) * 1000,
          time: 'Just now',
          method: gwName,
          ref: gwPrefix + '-' + Math.floor(10000000 + Math.random() * 90000000),
          status: 'Completed',
          positive: false
        },
        {
          id: 'TXN-' + randomNum + '-03',
          title: 'Admission Fee',
          category: 'fee',
          account: 'Registration Fee',
          amount: 200,
          time: 'Just now',
          method: gwName,
          ref: gwPrefix + '-' + Math.floor(10000000 + Math.random() * 90000000),
          status: 'Completed',
          positive: false
        }
      ];

      try {
        localStorage.setItem(APP_STORAGE_KEY, JSON.stringify({
          isRegistered: true,
          member: appState.member
        }));
      } catch (e) { }

      document.getElementById('passCode').textContent = 'VTX-CBS-' + randomNum;
      document.getElementById('passName').textContent = appState.member.fullName;
      document.getElementById('passAccount').textContent = appState.member.memberNumber;

      openStepSheet('stepPassbook');
    }

    // Update clock display
    function startClock() {
      const now = new Date();
      const hrs = String(now.getHours()).padStart(2, '0');
      const mins = String(now.getMinutes()).padStart(2, '0');
      const timeText = `${hrs}:${mins}`;
      const clock = document.getElementById('clockDisplay');
      if (clock) clock.textContent = timeText;
      const heroTime = document.getElementById('heroTimeDisplay');
      if (heroTime) heroTime.textContent = timeText;
      const heroDate = document.getElementById('heroDateDisplay');
      if (heroDate) {
        heroDate.textContent = new Intl.DateTimeFormat('en-ET', {
          weekday: 'long', month: 'long', day: 'numeric'
        }).format(now);
      }
    }
    // Header turns solid once content scrolls beneath it (prevents ghosted/blurred text)
    (function () {
      const sc = document.getElementById('dashMainScroll');
      const stage = document.getElementById('phoneStage');
      if (sc && stage) sc.addEventListener('scroll', function () {
        stage.classList.toggle('vx-under', sc.scrollTop > 6);
      }, { passive: true });
    })();
    setInterval(startClock, 10000);
    startClock();

    // Start

    // NOTIFICATION & ANNOUNCEMENT HANDLERS
    const NOTIF_DATA = {
      dividend: {
        tag: 'Cooperative Payout',
        time: 'Today · 10:45 AM',
        title: '12.0% Annual Dividend Declared for 2026',
        body: 'The Vertex SACCO General Assembly has officially ratified an extraordinary 12.0% annual dividend payout for all registered share capital holders. Payouts are guaranteed and credited directly to member savings accounts.',
        label1: 'Dividend Rate',
        val1: '12.0% p.a.',
        label2: 'Authorized By',
        val2: 'SACCO Board',
        actionText: 'View Share Capital & Payout',
        action: function () {
          closeNotifPopout();
          closeNotifDrawer();
          openDividendModal();
        }
      },
      credit: {
        tag: 'Credit Facility',
        time: 'Today · 09:15 AM',
        title: '3.0x Borrowing Multiplier Pre-Approved',
        body: 'Based on your timely savings contribution track record, your institutional credit ceiling has been unlocked at 3x your total savings pledge with zero collateral required.',
        label1: 'Available Limit',
        val1: 'ETB 3,000.00',
        label2: 'Interest Rate',
        val2: '9.5% Fixed',
        actionText: 'Calculate Instant Credit',
        action: function () {
          closeNotifPopout();
          closeNotifDrawer();
          openLoanModal();
        }
      },
      welcome: {
        tag: 'Member Rights',
        time: 'Yesterday · 04:30 PM',
        title: 'Welcome to Vertex SACCO',
        body: 'Your institutional member account has been registered on the Core Banking System (CBS V2). You now enjoy democratic voting rights (1 Member = 1 Vote) and guaranteed savings growth.',
        label1: 'Member Tier',
        val1: 'Active Class A',
        label2: 'Branch Desk',
        val2: 'Bole Main #04',
        actionText: 'Open Digital Passbook',
        action: function () {
          closeNotifPopout();
          closeNotifDrawer();
          openPassbookModal();
        }
      }
    };

    let currentNotifKey = 'dividend';

    function openNotifDrawer() {
      const modal = document.getElementById('modalNotif');
      if (modal) modal.classList.add('active');
    }

    function closeNotifDrawer() {
      const modal = document.getElementById('modalNotif');
      if (modal) modal.classList.remove('active');
    }

    function openNotifPopout(key) {
      const data = NOTIF_DATA[key];
      if (!data) return;
      currentNotifKey = key;

      document.getElementById('popoutTag').textContent = data.tag;
      document.getElementById('popoutTime').textContent = data.time;
      document.getElementById('popoutTitle').textContent = data.title;
      document.getElementById('popoutBody').textContent = data.body;
      document.getElementById('popoutMetaLabel1').textContent = data.label1;
      document.getElementById('popoutMetaVal1').textContent = data.val1;
      document.getElementById('popoutMetaLabel2').textContent = data.label2;
      document.getElementById('popoutMetaVal2').textContent = data.val2;
      document.getElementById('popoutActionText').textContent = data.actionText;

      const popout = document.getElementById('modalNotifDetail');
      if (popout) popout.classList.add('active');
    }

    function closeNotifPopout() {
      const popout = document.getElementById('modalNotifDetail');
      if (popout) popout.classList.remove('active');
    }

    function executeNotifAction() {
      const data = NOTIF_DATA[currentNotifKey];
      if (data && typeof data.action === 'function') {
        data.action();
      }
    }

    initLifecycle();
    document.addEventListener("DOMContentLoaded", () => { setTimeout(initAdCarousel, 500); });


    /* ====================================================================
       PROFILE CATEGORY TABS & LANGUAGE PREFERENCE LOGIC
       ==================================================================== */
    function switchProfileTab(tabName) {
      const tabs = ['profile', 'ranking', 'settings', 'about'];
      tabs.forEach(t => {
        const btn = document.getElementById('profTabBtn_' + t);
        const content = document.getElementById('profTabContent_' + t);
        if (btn) btn.classList.toggle('active', t === tabName);
        if (content) {
          if (t === tabName) {
            content.style.display = 'flex';
          } else {
            content.style.display = 'none';
          }
        }
      });

      const headerTitles = {
        profile: { title: 'Member Profile', badge: 'Level 4 · Emerald' },
        ranking: { title: 'Cooperative Prestige', badge: 'Top 2% Standing' },
        settings: { title: 'Settings & Language', badge: 'Preferences' },
        about: { title: 'About Vertex & Branches', badge: '5 GPS Locations' }
      };
      const titleEl = document.getElementById('profSectionTitle');
      const badgeEl = document.getElementById('profSectionBadge');
      if (titleEl && headerTitles[tabName]) titleEl.textContent = headerTitles[tabName].title;
      if (badgeEl && headerTitles[tabName]) badgeEl.textContent = headerTitles[tabName].badge;
    }

    // GPS & GOOGLE MAPS NAVIGATION DISPATCHER
    const VERTEX_BRANCH_COORDINATES = {
      bole: { lat: 8.9983, lng: 38.7876, name: 'Vertex SACCO Bole Medhanialem Flagship HQ, Edna Mall Plaza, Addis Ababa' },
      kazanchis: { lat: 9.0175, lng: 38.7675, name: 'Vertex SACCO Kazanchis Financial District, Niger St, Addis Ababa' },
      piassa: { lat: 9.0345, lng: 38.7523, name: 'Vertex SACCO Piassa Heritage Branch, Churchill Ave, Addis Ababa' },
      mexico: { lat: 9.0108, lng: 38.7454, name: 'Vertex SACCO Mexico Square Hub, Genete Plaza, Addis Ababa' },
      megenagna: { lat: 9.0221, lng: 38.8024, name: 'Vertex SACCO Megenagna Express Center, Marathon Motor Complex, Addis Ababa' }
    };

    function highlightBranchGps(branchKey) {
      try {
        const pins = document.querySelectorAll('.gps-branch-pin');
        pins.forEach(p => p.classList.remove('active'));
        const activePin = document.querySelector('.gps-branch-pin.p-' + branchKey);
        if (activePin) activePin.classList.add('active');

        const pills = document.querySelectorAll('.gps-dock-pill');
        pills.forEach(btn => {
          btn.classList.remove('active');
          const txt = (btn.textContent || '').toLowerCase();
          if (txt.includes(branchKey.toLowerCase())) {
            btn.classList.add('active');
          }
        });
      } catch (e) {
        console.error('highlightBranchGps error:', e);
      }
    }

    function openBranchGps(branchKey) {
      highlightBranchGps(branchKey);
      const b = VERTEX_BRANCH_COORDINATES[branchKey] || VERTEX_BRANCH_COORDINATES.bole;
      showToast(`Opening Google Maps navigation for ${b.name.split(',')[0]}...`);
      const mapsUrl = `https://www.google.com/maps/search/?api=1&query=${b.lat},${b.lng}+(${encodeURIComponent(b.name)})`;
      window.open(mapsUrl, '_blank');
    }

    function openAllBranchesGoogleMaps() {
      showToast('Opening Vertex SACCO Branch Network on Google Maps...');
      const allMapsUrl = 'https://www.google.com/maps/search/Vertex+SACCO+Addis+Ababa';
      window.open(allMapsUrl, '_blank');
    }

    let currentAppLanguage = 'en';

    function setAppLanguage(lang) {
      currentAppLanguage = lang;
      const langs = ['en', 'am', 'om'];
      langs.forEach(l => {
        const btn = document.getElementById('btnLang' + l.charAt(0).toUpperCase() + l.slice(1));
        if (btn) btn.classList.toggle('active', l === lang);
      });

      const badge = document.getElementById('activeLangBadge');
      const langConfig = {
        'en': { label: 'English', toast: 'Language set to English · የእንግሊዝኛ ቋንቋ' },
        'am': { label: 'አማርኛ (Amharic)', toast: 'ቋንቋ ወደ አማርኛ ተቀይሯል · Language: Amharic' },
        'om': { label: 'Afaan Oromoo', toast: 'Afaan Oromootitti jijjiirameera · Language: Oromiffa' }
      };
      const cfg = langConfig[lang] || langConfig['en'];
      if (badge) badge.textContent = cfg.label;

      try {
        localStorage.setItem('VERTEX_APP_LANG', lang);
      } catch (e) { }

      if (typeof showToast === 'function') {
        showToast(cfg.toast);
      }
    }

    // Restore saved language on boot
    try {
      const savedLang = localStorage.getItem('VERTEX_APP_LANG');
      if (savedLang) {
        setTimeout(() => {
          const langs = ['en', 'am', 'om'];
          langs.forEach(l => {
            const btn = document.getElementById('btnLang' + l.charAt(0).toUpperCase() + l.slice(1));
            if (btn) btn.classList.toggle('active', l === savedLang);
          });
          const badge = document.getElementById('activeLangBadge');
          if (badge) {
            if (savedLang === 'am') badge.textContent = 'አማርኛ (Amharic)';
            else if (savedLang === 'om') badge.textContent = 'Afaan Oromoo';
            else badge.textContent = 'English';
          }
        }, 100);
      }
    } catch (e) { }

    // Utility function for safe HTML rendering in AI Chat
    function escapeHtml(text) {
      if (!text) return '';
      const div = document.createElement('div');
      div.textContent = text;
      return div.innerHTML;
    }

    /* ====================================================================
       VERTEX AI ASSISTANT CHAT & INTELLIGENCE LOGIC
       ==================================================================== */
    function openAiAssistantModal() {
      const modal = document.getElementById('modalAiAssistant');
      if (!modal) return;
      modal.classList.add('active');
      const fab = document.getElementById('saccoFloatingAiBtn');
      if (fab) fab.classList.add('ai-modal-hidden');
      const input = document.getElementById('aiChatInput');
      if (input) setTimeout(() => input.focus(), 300);
    }

    function closeAiAssistantModal() {
      const modal = document.getElementById('modalAiAssistant');
      if (modal) modal.classList.remove('active');
      const fab = document.getElementById('saccoFloatingAiBtn');
      if (fab) fab.classList.remove('ai-modal-hidden');
    }

    function sendAiQuickPrompt(promptText) {
      const input = document.getElementById('aiChatInput');
      if (input) {
        input.value = promptText;
        submitAiChat();
      }
    }

    function submitAiChat() {
      const input = document.getElementById('aiChatInput');
      if (!input) return;
      const q = input.value.trim();
      if (!q) return;

      const thread = document.getElementById('aiChatThread');
      if (!thread) return;

      // Add user bubble
      const userMsg = document.createElement('div');
      userMsg.className = 'ai-msg user';
      userMsg.innerHTML = `<div class="ai-msg-bubble">${escapeHtml(q)}</div><span class="ai-msg-time">Just now</span>`;
      thread.appendChild(userMsg);
      input.value = '';
      thread.scrollTop = thread.scrollHeight;

      // Add animated typing indicator
      const typingMsg = document.createElement('div');
      typingMsg.className = 'ai-msg bot';
      typingMsg.id = 'aiTypingIndicator';
      typingMsg.innerHTML = `<div class="ai-msg-bubble ai-typing-bubble"><span class="ai-typing-dot"></span><span class="ai-typing-dot"></span><span class="ai-typing-dot"></span></div>`;
      thread.appendChild(typingMsg);
      thread.scrollTop = thread.scrollHeight;

      // Bot response generator
      setTimeout(() => {
        const indicator = document.getElementById('aiTypingIndicator');
        if (indicator) indicator.remove();

        const lowerQ = q.toLowerCase();
        let replyText = '';
        let actionBtnHtml = '';

        if (lowerQ.includes('work') || lowerQ.includes('how') || lowerQ.includes('system')) {
          replyText = `<b>How Vertex SACCO Works:</b><br>1. <b>Customer Mobile App:</b> Self-register via Fayda ID or Phone OTP, pick Shares &amp; Savings, pay via Telebirr/CBE Birr/Chapa, and get your Digital Passbook.<br>2. <b>Branch Staff CBS:</b> Desk officers manage onboarding, Finance, Loans, and Settings.`;
          actionBtnHtml = `<a href="vertex-assistant.html" class="btn-sheet-submit" style="display:inline-block;text-decoration:none;padding:7px 12px;font-size:11px;margin-top:6px;border-radius:9999px">Open Full System Guide &amp; Request Desk →</a>`;
        } else if (lowerQ.includes('where') || lowerQ.includes('officer') || lowerQ.includes('staff') || lowerQ.includes('desk') || lowerQ.includes('coa') || lowerQ.includes('finance')) {
          replyText = `<b>Where Functions Are Located:</b><br>• <b>Customer App:</b> Tap <i>Deposit</i>, <i>Instant Credit</i>, <i>Loans</i>, or <i>Savings</i> on your Dashboard.<br>• <b>Desk Officer CBS:</b> Open <code>member-registration.html</code> and use the left sidebar (Dashboard, Registration, Setting &amp; Configuration, Finance, Loan, Reports).`;
          actionBtnHtml = `<a href="vertex-assistant.html" class="btn-sheet-submit" style="display:inline-block;text-decoration:none;padding:7px 12px;font-size:11px;margin-top:6px;border-radius:9999px">Open Interactive Navigator →</a>`;
        } else if (lowerQ.includes('payment') || lowerQ.includes('telebirr') || lowerQ.includes('cbe') || lowerQ.includes('chapa') || lowerQ.includes('gateway')) {
          replyText = `<b>Payment Gateways:</b> We support <b>Telebirr</b>, <b>CBE Birr</b>, <b>AwashBirr</b>, <b>Amole</b>, and <b>Chapa</b>. You'll see the gateway selector right before account activation and inside Deposit, Instant Credit, and Savings Plans.`;
          actionBtnHtml = `<button type="button" class="btn-sheet-submit" onclick="closeAiAssistantModal();openDepositModal('savings')" style="padding:7px 12px;font-size:11px;margin-top:6px;border-radius:9999px">Open Deposit &amp; Gateways →</button>`;
        } else if (lowerQ.includes('loan') || lowerQ.includes('credit') || lowerQ.includes('borrow')) {
          replyText = `Based on your compulsory savings of <b>ETB 1,000.00</b>, your pre-approved 3X credit limit is <b>ETB 3,000.00</b> at a guaranteed co-op rate of <b>9.5% p.a.</b> fixed. We also have 8 specialized loan categories available!`;
          actionBtnHtml = `<button type="button" class="btn-sheet-submit" onclick="closeAiAssistantModal();openLoanCatalogModal()" style="padding:7px 12px;font-size:11px;margin-top:6px;border-radius:9999px">Explore 8 Loan Types →</button>`;
        } else if (lowerQ.includes('saving') || lowerQ.includes('yield') || lowerQ.includes('interest')) {
          replyText = `Your Member Regular Savings earn <b>8.5% p.a.</b> compound yield! You can also open <b>Kids Future Savings (9.5%)</b> or <b>Voluntary Flexible (7.5%)</b> accounts with zero ledger fees.`;
          actionBtnHtml = `<button type="button" class="btn-sheet-submit" onclick="closeAiAssistantModal();openSavingsAccountsModal()" style="padding:7px 12px;font-size:11px;margin-top:6px;border-radius:9999px">View Savings Plans →</button>`;
        } else if (lowerQ.includes('dividend') || lowerQ.includes('share')) {
          replyText = `Vertex SACCO pays a projected <b>12% annual dividend</b> yield on all owned shares. Each share costs ETB 1,000 and pays approx ETB 120.00 / year directly to your savings account.`;
          actionBtnHtml = `<button type="button" class="btn-sheet-submit" onclick="closeAiAssistantModal();openDividendModal()" style="padding:7px 12px;font-size:11px;margin-top:6px;border-radius:9999px">Manage Shares &amp; Yield →</button>`;
        } else if (lowerQ.includes('win') || lowerQ.includes('earn') || lowerQ.includes('bonus') || lowerQ.includes('affiliate')) {
          replyText = `Invite colleagues with your promo coupon <b>VTX-WIN8841</b>! You earn <b>ETB 100</b> upon registration and <b>ETB 500+</b> when they fund their savings.`;
          actionBtnHtml = `<button type="button" class="btn-sheet-submit" onclick="closeAiAssistantModal();openWinAndEarnModal()" style="padding:7px 12px;font-size:11px;margin-top:6px;border-radius:9999px">Open Win &amp; Earn Hub →</button>`;
        } else if (lowerQ.includes('rank') || lowerQ.includes('level') || lowerQ.includes('prestige') || lowerQ.includes('diamond')) {
          replyText = `You are currently at <b>Level 4 · Emerald Tier</b> with <b>2,850 / 3,500 XP (81%)</b>. You only need 650 XP to unlock <b>Diamond Tier</b> and access 4.0X borrowing!`;
          actionBtnHtml = `<button type="button" class="btn-sheet-submit" onclick="closeAiAssistantModal();switchDashTab('profile');switchProfileTab('ranking');" style="padding:7px 12px;font-size:11px;margin-top:6px;border-radius:9999px">View Prestige Ranking →</button>`;
        } else {
          replyText = `I am here to guide you across all 6 core facilities: Deposit (0% fee), Instant Credit (30 sec), Loans (8 types), Win & Earn (ETB 500+), Dividends (12%), and Savings (3 plans). How may I assist further?`;
        }

        const botMsg = document.createElement('div');
        botMsg.className = 'ai-msg bot';
        botMsg.innerHTML = `<div class="ai-msg-bubble">${replyText}${actionBtnHtml}</div><span class="ai-msg-time">Just now</span>`;
        thread.appendChild(botMsg);
        thread.scrollTop = thread.scrollHeight;
      }, 450);
    }

  

    (function initDraggableAiBtn() {
      const btn = document.getElementById('saccoFloatingAiBtn');
      if (!btn) return;
      let dragging = false, moved = false, startX = 0, startY = 0, origLeft = 0, origTop = 0;

      function onStart(cx, cy) {
        const rect = btn.getBoundingClientRect();
        const parentRect = (btn.offsetParent || document.body).getBoundingClientRect();
        dragging = true;
        moved = false;
        startX = cx;
        startY = cy;
        origLeft = rect.left - parentRect.left;
        origTop = rect.top - parentRect.top;
        /* inline !important is needed to beat the stylesheet's pinned top/right rules */
        btn.style.setProperty('right', 'auto', 'important');
        btn.style.setProperty('bottom', 'auto', 'important');
        btn.style.setProperty('left', origLeft + 'px', 'important');
        btn.style.setProperty('top', origTop + 'px', 'important');
        btn.style.setProperty('transition', 'none', 'important');
        btn.style.setProperty('transform', 'scale(1.1)', 'important');
        btn.style.cursor = 'grabbing';
      }

      function onMove(cx, cy) {
        if (!dragging) return;
        const dx = cx - startX;
        const dy = cy - startY;
        if (Math.abs(dx) > 4 || Math.abs(dy) > 4) moved = true;
        if (!moved) return;
        const parent = btn.offsetParent || document.body;
        const maxX = Math.max(0, parent.clientWidth - btn.offsetWidth - 6);
        const maxY = Math.max(0, parent.clientHeight - btn.offsetHeight - 6);
        const nx = Math.min(Math.max(6, origLeft + dx), maxX);
        const ny = Math.min(Math.max(6, origTop + dy), maxY);
        btn.style.setProperty('left', nx + 'px', 'important');
        btn.style.setProperty('top', ny + 'px', 'important');
      }

      function onEnd() {
        if (!dragging) return;
        dragging = false;
        btn.style.cursor = 'grab';
        btn.style.removeProperty('transition');
        btn.style.removeProperty('transform');
        if (!moved && typeof openAiAssistantModal === 'function') {
          openAiAssistantModal();
        }
      }

      btn.addEventListener('mousedown', e => { e.preventDefault(); onStart(e.clientX, e.clientY); });
      window.addEventListener('mousemove', e => onMove(e.clientX, e.clientY));
      window.addEventListener('mouseup', onEnd);

      btn.addEventListener('touchstart', e => {
        if (e.touches.length === 1) onStart(e.touches[0].clientX, e.touches[0].clientY);
      }, { passive: true });
      window.addEventListener('touchmove', e => {
        if (dragging && e.touches.length === 1) onMove(e.touches[0].clientX, e.touches[0].clientY);
      }, { passive: true });
      window.addEventListener('touchend', onEnd);
    })();
    function openAppsModal() {
      const m = document.getElementById('modalApps');
      if (m) m.classList.add('active');
    }
    function closeAppsModal() {
      const m = document.getElementById('modalApps');
      if (m) m.classList.remove('active');
    }
    function setCustomSavings(val) {
      const num = parseInt(val, 10) || 0;
      const err = document.getElementById('customSavingsErr');
      if (err) err.classList.toggle('show', num > 0 && num < 500);
      document.querySelectorAll('#savingsGrid .vx-chip').forEach(c => c.classList.remove('active'));
      appState.member.monthlySavings = num >= 500 ? num : 500;
      if (typeof calcCBS === 'function') calcCBS();
    }
  

    /* Visual only: moves the background with the dashboard scroll and flips header text colour once the
       header area has scrolled over the light part of the background */
    (function () {
      var sc = document.getElementById('dashMainScroll');
      var st = document.getElementById('phoneStage');
      if (!sc || !st) return;
      function sync() {
        var y = sc.scrollTop;
        st.style.setProperty('--vx-scroll', y + 'px');
        st.classList.toggle('vx-scrolled', y > 300);
      }
      sc.addEventListener('scroll', sync, { passive: true });
      sync();
    })();
  

/* ============================================================================
   MOBILE MEMBER ACCOUNTS: HIDE/SHOW BALANCES + NEW SAVING ACCOUNT + MANAGE
   ============================================================================ */
let accAmountsHidden = false;
const CUSTOM_SAVING_ACCOUNTS = [];

function toggleAccAmounts() {
  accAmountsHidden = !accAmountsHidden;
  const targets = ['accSavingsVal', 'accShareVal', 'accEmergencyVal'];
  targets.forEach(id => {
    const el = document.getElementById(id);
    if (!el) return;
    if (accAmountsHidden) {
      if (!el.dataset.realVal) el.dataset.realVal = el.textContent;
      el.textContent = 'ETB ••••••';
    } else if (el.dataset.realVal) {
      el.textContent = el.dataset.realVal;
    }
  });
  document.querySelectorAll('#dashTabAccounts .acc-bal-mask').forEach(el => {
    if (accAmountsHidden) {
      if (!el.dataset.realVal) el.dataset.realVal = el.textContent;
      el.textContent = 'ETB ••••••';
    } else if (el.dataset.realVal) {
      el.textContent = el.dataset.realVal;
    }
  });
  const btn = document.getElementById('accEyeBtn');
  if (btn) btn.style.opacity = accAmountsHidden ? '0.65' : '1';
}

function openNewSavingSheet() {
  let sheet = document.getElementById('customSavingSheet');
  if (!sheet) {
    sheet = document.createElement('div');
    sheet.id = 'customSavingSheet';
    sheet.style.cssText = 'position:absolute;inset:0;background:rgba(18,34,20,0.45);backdrop-filter:none;z-index:260;display:flex;align-items:flex-end;justify-content:center;animation:fadeIn .2s ease';
    sheet.innerHTML = `<div style="width:100%;background:#fff;border-radius:24px 24px 0 0;padding:18px 18px 24px;box-shadow:0 -12px 32px rgba(18,34,20,0.18)">
      <div style="width:36px;height:4px;border-radius:99px;background:#D1D5DB;margin:0 auto 12px"></div>
      <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:12px">
        <b style="font-size:15px;color:#111B12">New Saving Account</b>
        <button type="button" onclick="document.getElementById('customSavingSheet').remove()" style="border:none;background:#F1F1F1;width:28px;height:28px;border-radius:50%;cursor:pointer;font-size:15px">&times;</button>
      </div>
      <div style="display:flex;flex-direction:column;gap:10px;margin-bottom:14px">
        <select id="newSavTypeInp" class="video-input-field" style="width:100%">
          <option>Women's Savings (9.5% p.a.)</option>
          <option>Kids Future Savings (9.5% p.a.)</option>
          <option>Education Fund (9.0% p.a.)</option>
          <option>Wedding Goal (8.5% p.a.)</option>
          <option>Hajj / Umrah Savings (9.0% p.a.)</option>
        </select>
        <input id="newSavAmtInp" type="number" class="video-input-field" placeholder="Initial Deposit (ETB)" value="500">
        <input id="newSavPledgeInp" type="number" class="video-input-field" placeholder="Monthly Pledge (ETB)" value="300">
      </div>
      <button type="button" class="btn-sheet-submit" onclick="submitNewSavingSheet()" style="border-radius:9999px">Create Saving Account</button>
    </div>`;
    (document.getElementById('phoneStage') || document.body).appendChild(sheet);
  }
}

function submitNewSavingSheet() {
  const type = document.getElementById('newSavTypeInp')?.value || 'Women\'s Savings';
  const amt = Math.max(0, parseFloat(document.getElementById('newSavAmtInp')?.value || '0') || 0);
  const pledge = Math.max(0, parseFloat(document.getElementById('newSavPledgeInp')?.value || '0') || 0);
  CUSTOM_SAVING_ACCOUNTS.unshift({
    id: 'SAV-' + Math.floor(1000 + Math.random() * 9000),
    name: type.split(' (')[0],
    rate: '9.5% p.a.',
    balance: amt,
    pledge: pledge,
    status: 'Active'
  });
  document.getElementById('customSavingSheet')?.remove();
  renderCustomSavingsCards();
  if (typeof showToast === 'function') showToast(`${type.split(' (')[0]} account created!`);
}

function manageMobileAccount(idx) {
  const acc = CUSTOM_SAVING_ACCOUNTS[idx];
  if (!acc) return;
  document.getElementById('manageAccSheet')?.remove();
  const sheet = document.createElement('div');
  sheet.id = 'manageAccSheet';
  sheet.style.cssText = 'position:absolute;inset:0;background:rgba(18,34,20,0.45);backdrop-filter:none;z-index:260;display:flex;align-items:flex-end;justify-content:center';
  sheet.innerHTML = `<div style="width:100%;background:#fff;border-radius:24px 24px 0 0;padding:18px 18px 24px;box-shadow:0 -12px 32px rgba(18,34,20,0.18)">
    <div style="width:36px;height:4px;border-radius:99px;background:#D1D5DB;margin:0 auto 12px"></div>
    <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:12px">
      <div><b style="font-size:15px;color:#111B12">${acc.name}</b><div style="font-size:11px;color:#808D81">${acc.id}</div></div>
      <button type="button" onclick="document.getElementById('manageAccSheet').remove()" style="border:none;background:#F1F1F1;width:28px;height:28px;border-radius:50%;cursor:pointer;font-size:15px">&times;</button>
    </div>
    <div style="display:flex;flex-direction:column;gap:8px">
      <button type="button" class="btn-sheet-submit" style="border-radius:9999px" onclick="document.getElementById('manageAccSheet').remove();if(typeof openDepositModal==='function'){openDepositModal('${acc.id}');}else{acc.balance+=500;renderCustomSavingsCards();}">+ Deposit to Account</button>
      <button type="button" onclick="CUSTOM_SAVING_ACCOUNTS[${idx}].status=CUSTOM_SAVING_ACCOUNTS[${idx}].status==='Active'?'Frozen':'Active';document.getElementById('manageAccSheet').remove();renderCustomSavingsCards();if(typeof showToast==='function')showToast('Account status updated');" style="padding:11px;border-radius:9999px;border:1px solid rgba(47,78,51,0.18);background:#F1F1F1;color:#1B2D1D;font-size:12.5px;font-weight:700;cursor:pointer">${acc.status === 'Active' ? 'Freeze Account' : 'Activate Account'}</button>
      <button type="button" ${acc.closure?'disabled':''} onclick="openCloseAccountForm(${idx})" style="padding:11px;border-radius:9999px;border:1px solid rgba(220,38,38,0.2);background:#FEF2F2;color:#DC2626;font-size:12.5px;font-weight:700;cursor:pointer">${acc.closure ? 'Closure requested · ' + acc.closure.ref : 'Close Account'}</button>
    </div>
  </div>`;
  (document.getElementById('phoneStage') || document.body).appendChild(sheet);
}

function renderCustomSavingsCards() {
  const box = document.getElementById('customSavingsCards');
  if (!box) return;
  box.innerHTML = CUSTOM_SAVING_ACCOUNTS.map((a, idx) => `
    <div style="background:linear-gradient(180deg, #FFFFFF 68%, rgba(83, 254, 122, 0.05) 100%);border:0.5px solid rgba(83, 254, 122, 0.22);border-radius:18px;padding:14px;box-shadow:0 4px 14px rgba(22,37,23,0.03)">
      <div style="display:flex;justify-content:space-between;align-items:flex-start;margin-bottom:6px">
        <div>
          <div style="font-size:13px;font-weight:700;color:#111B12">${a.name}</div>
          <div style="font-size:10px;color:#1B2D1D;font-weight:600">${a.rate} &bull; ${a.id}</div>
        </div>
        <span style="font-size:9.5px;font-weight:600;padding:2px 8px;border-radius:9999px;background:${a.status === 'Active' ? '#EBF4F2' : '#FEF3C7'};color:${a.status === 'Active' ? '#1B2D1D' : '#92400E'}">${a.closure ? 'Closure pending' : a.status}</span>
      </div>
      <div class="acc-bal-mask" style="font-family:'Space Grotesk';font-size:22px;font-weight:800;color:#111B12;margin-bottom:8px">${accAmountsHidden ? 'ETB ••••••' : 'ETB ' + a.balance.toLocaleString(undefined, { minimumFractionDigits: 2 })}</div>
      <div style="display:flex;justify-content:space-between;align-items:center;font-size:10.5px;color:#808D81;border-top:0.5px solid rgba(0,0,0,0.05);padding-top:8px">
        <span>Pledge: <b style="color:#111B12">ETB ${a.pledge.toLocaleString()}/mo</b></span>
        <button type="button" onclick="manageMobileAccount(${idx})" style="padding:5px 12px;border-radius:9999px;border:1px solid rgba(47,78,51,0.18);background:#fff;color:#1B2D1D;font-size:11px;font-weight:700;cursor:pointer">Manage</button>
      </div>
    </div>
  `).join('');
}

/* ============================================================================
   MOBILE CREDIT & LOANS: HIDE/SHOW AMOUNTS + LOAN MANAGEMENT + PAYMENT GATEWAY
   ============================================================================ */
let loanAmountsHidden = false;
const MOBILE_USER_LOANS = [];

function toggleLoanAmounts() {
  loanAmountsHidden = !loanAmountsHidden;
  const lim = document.getElementById('loanTabLimit');
  if (lim) {
    if (loanAmountsHidden) {
      if (!lim.dataset.realVal) lim.dataset.realVal = lim.textContent;
      lim.textContent = 'ETB ••••••';
    } else if (lim.dataset.realVal) {
      lim.textContent = lim.dataset.realVal;
    }
  }
  const btn = document.getElementById('loanEyeBtn');
  if (btn) btn.style.opacity = loanAmountsHidden ? '0.65' : '1';
  renderMobileLoansList();
}

// Original openLoanModal() preserved for native Instant Loan UI & animation

function loanOwed(ln) { return ln.loaned + (ln.interest || 0); }
function loanLeft(ln) { return Math.max(0, loanOwed(ln) - ln.paid); }

function payMobileLoan(idx) {
  const ln = MOBILE_USER_LOANS[idx];
  if (!ln) return;
  const rem = loanLeft(ln);
  if (rem <= 0) return;
  document.getElementById('payLoanSheet')?.remove();
  const sheet = document.createElement('div');
  sheet.id = 'payLoanSheet';
  sheet.style.cssText = 'position:absolute;inset:0;background:rgba(18,34,20,0.45);backdrop-filter:none;z-index:260;display:flex;align-items:flex-end;justify-content:center';
  sheet.innerHTML = `<div class="vxr-panel">
    <div class="vxr-handle"></div>
    <div class="vxr-head">
      <div><b class="vxr-title">Repay</b></div>
      <button type="button" onclick="document.getElementById('payLoanSheet').remove()" class="sheet-circle-btn" aria-label="Close"><svg class="vi" width="14" height="14" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><use href="#vi-close"/></svg></button>
    </div>
    <div class="vxp-sum">
      <label class="vxp-input"><span>ETB</span><input id="payLoanAmtInp" aria-label="Amount" type="number" inputmode="decimal" value="${Math.min(rem, 500)}" min="1" max="${rem}" oninput="syncLoanPay(${rem})"></label>
      <div class="vxp-stats">
        <div><span>Remaining</span><b>ETB ${rem.toLocaleString()}</b></div>
        <div><span>Interest 9.5%</span><b>ETB ${(ln.interest || 0).toLocaleString()}</b></div>
        <div><span>After this</span><b id="payLoanAfter"></b></div>
      </div>
    </div>
    <div class="vxr-quick">
      ${[500,1000].filter(v => v < rem).map(v => `<button type="button" data-v="${v}" onclick="setLoanPay(${v},${rem})">${v.toLocaleString()}</button>`).join('')}
      <button type="button" data-v="${rem}" onclick="setLoanPay(${rem},${rem})">Full</button>
    </div>
    <div class="vxr-banks" id="payLoanBankGrid">
      <button type="button" class="sacco-gw-card vxr-bank active" onclick="selectLoanPayBank(this,'Telebirr SuperApp','0911 00 44 88')">
        <span class="vxr-logo"><img src="assets/app/png-7d614c7c.png" alt="Telebirr"></span>
        <span class="vxr-bank-name">Telebirr</span>
      </button>
      <button type="button" class="sacco-gw-card vxr-bank" onclick="selectLoanPayBank(this,'CBE Birr','0911 00 44 88')">
        <span class="vxr-logo"><img src="assets/app/png-f5d09a4b.png" alt="CBE Birr"></span>
        <span class="vxr-bank-name">CBE Birr</span>
      </button>
      <button type="button" class="sacco-gw-card vxr-bank" onclick="selectLoanPayBank(this,'CBE Bank','1000482910442')">
        <span class="vxr-logo"><img src="assets/app/png-77770579.png" alt="CBE"></span>
        <span class="vxr-bank-name">CBE</span>
      </button>
      <button type="button" class="sacco-gw-card vxr-bank" onclick="selectLoanPayBank(this,'Awash Bank','0132084910200')">
        <span class="vxr-logo"><img src="assets/app/png-2cd9a993.png" alt="Awash"></span>
        <span class="vxr-bank-name">Awash</span>
      </button>
      <button type="button" class="sacco-gw-card vxr-bank" onclick="selectLoanPayBank(this,'Dashen Bank','5019283746100')">
        <span class="vxr-logo"><img src="assets/app/png-f009e217.png" alt="Dashen"></span>
        <span class="vxr-bank-name">Dashen</span>
      </button>
      <button type="button" class="sacco-gw-card vxr-bank" onclick="selectLoanPayBank(this,'Chapa','CHAPA-VTX-8820')">
        <span class="vxr-logo"><img src="assets/app/png-a9b702fc.png" alt="Chapa"></span>
        <span class="vxr-bank-name">Chapa</span>
      </button>
    </div>
    <div class="vxr-numbox vxp-acc">
      <div><span id="payLoanBankLabel" class="vxp-bank">Telebirr SuperApp</span><b id="payLoanAccNum" class="vxr-num">0911 00 44 88</b></div>
      <button type="button" onclick="navigator.clipboard?.writeText(document.getElementById('payLoanAccNum').textContent);if(typeof showToast==='function')showToast('Copied!')" class="vxr-copy" aria-label="Copy account number"><svg class="vi" width="16" height="16" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><use href="#vi-copy"/></svg></button>
    </div>
    <div class="vxr-field"><input id="payLoanFtInp" aria-label="Transaction reference" type="text" placeholder="Transaction ref" autocomplete="off" oninput="syncLoanPay(${rem})"></div>
    <button type="button" id="payLoanBtn" class="vxr-pay" onclick="confirmMobileLoanPay(${idx})">Confirm Repayment</button>
  </div>`;
  (document.getElementById('phoneStage') || document.body).appendChild(sheet);
  syncLoanPay(rem);
}

function setLoanPay(v, rem) {
  document.getElementById('payLoanAmtInp').value = v;
  syncLoanPay(rem);
}

function syncLoanPay(rem) {
  const v = parseFloat(document.getElementById('payLoanAmtInp').value) || 0;
  const ok = v > 0 && v <= rem;
  document.querySelectorAll('#payLoanSheet .vxr-quick button').forEach(b => b.classList.toggle('active', Number(b.dataset.v) === v));
  const btn = document.getElementById('payLoanBtn');
  const ref = document.getElementById('payLoanFtInp').value.trim();
  document.getElementById('payLoanAfter').textContent = ok ? 'ETB ' + (rem - v).toLocaleString() : '—';
  btn.disabled = !ok || !ref;
  btn.textContent = ok ? (!ref ? 'Enter transaction ref' : `Pay ETB ${v.toLocaleString()}`) : v > rem ? `Maximum is ETB ${rem.toLocaleString()}` : 'Enter an amount';
}

function confirmMobileLoanPay(idx) {
  const ln = MOBILE_USER_LOANS[idx];
  if (!ln) return;
  const rem = loanLeft(ln);
  const payAmt = Math.min(rem, Math.max(0, parseFloat(document.getElementById('payLoanAmtInp')?.value || '0') || 0));
  const ft = (document.getElementById('payLoanFtInp')?.value || '').trim();
  if (payAmt <= 0) return;
  if (!ft) {
    if (typeof showToast === 'function') showToast('Please attach FT / Reference Number');
    return;
  }
  const via = document.getElementById('payLoanBankLabel')?.textContent || 'Vertex SACCO';
  document.getElementById('payLoanSheet')?.remove();
  ln.paid += payAmt;
  ln.status = ln.paid >= loanOwed(ln) ? 'Paid Off' : 'Active';
  appState.dashboard.activeLoan = Math.max(0, appState.dashboard.activeLoan - payAmt);
  if (appState?.dashboard?.transactions) {
    appState.dashboard.transactions.unshift({
      id: 'PAY-' + Math.floor(1000 + Math.random() * 9000),
      title: `Loan repayment (${ln.id})`,
      category: 'loans',
      account: 'Loan ' + ln.id,
      amount: payAmt,
      time: 'Just now',
      method: via,
      ref: ft,
      status: 'Completed',
      positive: false
    });
    if (typeof refreshDashboardBalances === 'function') refreshDashboardBalances();
  }
  renderMobileLoansList();
  if (typeof showToast === 'function') showToast(`Paid ETB ${payAmt.toLocaleString()} (Ref: ${ft})`);
}

function pushMobileNotification(title, body) {
  const dot = document.querySelector('.sacco-notif-dot');
  if (dot) dot.style.display = 'block';
  const list = document.querySelector('#modalNotif .sacco-notif-list-clean') || document.querySelector('#modalNotif .sacco-modal-body');
  if (list) {
    const item = document.createElement('div');
    item.className = 'sacco-notif-row unread';
    item.innerHTML = `<div class="sacco-notif-row-left">
      <div class="sacco-notif-icon-box">
        <svg class="vi" width="16" height="16" style="color:#2F4E33" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-bolt"/></svg>
        <span class="sacco-notif-dot-pulse"></span>
      </div>
      <div class="sacco-notif-row-info">
        <div class="sacco-notif-row-top"><span class="sacco-notif-tag">LOAN REQUEST</span><span class="sacco-notif-time">Just now</span></div>
        <div class="sacco-notif-title">${title}</div>
        <div style="font-size:11px;color:#64748B;margin-top:2px">${body}</div>
      </div>
    </div>
    <span class="sacco-notif-chev">&rsaquo;</span>`;
    list.prepend(item);
  }
}

function renderMobileLoansList() {
  const container = document.getElementById('activeLoanContainer');
  if (!container) return;
  let box = document.getElementById('mobileLoansList');
  if (!box) {
    container.innerHTML = `<div class="vxr-ln-head">
      <div class="vxr-ln-h">My loans</div>
      <span id="mobileLoanCount" class="vxr-chip"></span>
    </div><div id="mobileLoansList" class="vxr-ln-list"></div>`;
    box = document.getElementById('mobileLoansList');
  }
  const cnt = document.getElementById('mobileLoanCount');
  if (cnt) cnt.textContent = MOBILE_USER_LOANS.length;
  if (!MOBILE_USER_LOANS.length) return;
  const mask = v => loanAmountsHidden ? 'ETB ••••••' : 'ETB ' + v.toLocaleString();
  const today = new Date(); today.setHours(0, 0, 0, 0);
  box.innerHTML = MOBILE_USER_LOANS.map((ln, idx) => {
    const rem = loanLeft(ln);
    const pending = ln.status === 'Pending Review';
    const due = ln.dueDate ? new Date(ln.dueDate + 'T00:00:00') : null;
    const days = due && !isNaN(due) ? Math.round((due - today) / 86400000) : null;
    const date = days === null ? '' : due.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' });
    let tone = '', state = ln.status, when = date ? 'Due ' + date : '';
    if (rem === 0) { tone = 'good'; state = 'Paid off'; when = ''; }
    else if (pending) { tone = 'wait'; state = 'In review'; when = 'We will notify you once reviewed'; }
    else if (days !== null && days < 0) { tone = 'late'; state = 'Overdue'; when = `${-days} day${days === -1 ? '' : 's'} late`; }
    else if (days !== null) { if (days === 0) when = 'Due today'; }
    const pct = ln.loaned ? Math.min(100, Math.round(ln.paid / loanOwed(ln) * 100)) : 0;
    return `<div class="vxr-ln">
      <div class="vxr-ln-top">
        <div class="vxr-ln-main"><div class="vxr-ln-t">${ln.purpose.replace(/\s*\(.*\)\s*$/, '')}</div></div>
        ${tone ? `<span class="vxr-state ${tone}">${state}</span>` : ''}
      </div>
      <div class="vxr-ln-amt">${mask(pending ? ln.loaned : rem)}</div>
      ${when && !pending ? `<div class="vxr-when ${tone}">${when}${ln.interest && rem > 0 ? ' · ' + mask(ln.interest) + ' interest' : ''}</div>` : ''}
      ${ln.paid > 0 && rem > 0 ? `<div class="vxr-bar"><i style="width:${loanAmountsHidden ? 0 : pct}%"></i></div>` : ''}
      ${rem > 0 && !pending ? `<button type="button" onclick="payMobileLoan(${idx})" class="btn-sheet-submit vxr-pay">Repay</button>` : ''}
    </div>`;
  }).join('');
}

function selectLoanPayBank(btn, label, acc) {
  btn.parentElement.querySelectorAll('button').forEach(b => {
    b.classList.remove('active');
  });
  btn.classList.add('active');
  const lbl = document.getElementById('payLoanBankLabel');
  const num = document.getElementById('payLoanAccNum');
  if (lbl) lbl.textContent = label;
  if (num) num.textContent = acc;
}
