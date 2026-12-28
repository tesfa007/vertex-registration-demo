    /* ========================================================
       VERTEX SACCO MOBILE APP LOGIC & STATE MACHINE
       ======================================================== */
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
        city: 'Addis Ababa',
        shares: 1,
        sharePrice: 0,
        monthlySavings: 0
      },
      dashboard: {
        activeTab: 'home',
        activeHeroCard: 'savings',
        isBalanceHidden: false,
        savingsBalance: 0,
        sharesCount: 0,
        sharePrice: 0,
        loanBalance: 0,
        depositTarget: 'savings',
        depositAmt: 0,
        transactions: []
      }
    };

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
      toast._timer = setTimeout(() => { toast.style.opacity = '0'; }, Math.max(1400, String(msg).length * 60));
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


    function openDividendModal() {
      const modal = document.getElementById('modalDividend');
      if (modal) modal.classList.add('active');
    }
    function closeDividendModal() {
      const modal = document.getElementById('modalDividend');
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
        'paneStepAccount',
        'paneStepDashboard'
      ];

      panes.forEach(p => {
        const el = document.getElementById(p);
        if (el) el.hidden = (p !== ('pane' + paneId.charAt(0).toUpperCase() + paneId.slice(1)));
      });

      // Dynamic titles & progress sync
      const titles = {
        'stepChannel': 'Your identity',
        'stepVerify': 'Your identity',
        'stepPassword': 'Create password',
        'stepPersonal': 'Personal info',
        'stepAddress': 'Address & nominee',
        'stepShares': 'Shares & savings',
        'stepAuthorize': 'Authorize & sign',
        'stepPayment': 'First payment',
        'stepPassbook': 'Application sent',
        'stepLogin': 'Member sign in',
        'stepAccount': 'Vertex SACCO',
        'stepDashboard': 'Member Dashboard'
      };

      document.getElementById('sheetTitle').textContent = titles[paneId] || 'Registration';

      const backBtn = document.getElementById('sheetBackBtn');
      backBtn.style.visibility = (paneId === 'stepChannel' || paneId === 'stepLogin' || paneId === 'stepDashboard' || paneId === 'stepPassbook' || paneId === 'stepAccount') ? 'hidden' : 'visible';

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
      if (enabled) { document.getElementById('toggleBiometrics').checked = false; vxLater('Fingerprint sign-in'); }
    }
    // A service that Vertex has not opened. It says so and offers the branch.
    function vxLater(what) { window.vxHome ? vxHome.later(what) : showToast(what + ' is not open yet'); }

    function togglePrivacySetting(enabled) {
      if (appState.dashboard.isBalanceHidden !== enabled) toggleBalancePrivacy();
      try { localStorage.setItem('vx-hide-balance', enabled ? '1' : ''); } catch (e) { }
      showToast(enabled ? 'Balance hidden' : 'Balance shown');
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
    // INVITE A FRIEND
    // --------------------------------------------------------
    function openWinAndEarnModal() {
      const codeEl = document.getElementById('myCouponCode');
      if (codeEl) {
        const memNum = (appState && appState.member && appState.member.memberNumber) || '0000';
        const cleanNum = memNum.replace(/\D/g, '').slice(-4) || '0000';
        codeEl.textContent = `VTX-WIN${cleanNum}`;
      }
      const modal = document.getElementById('modalWinAndEarn');
      if (modal) modal.classList.add('active');
    }

    function closeWinAndEarnModal() {
      const modal = document.getElementById('modalWinAndEarn');
      if (modal) modal.classList.remove('active');
    }







    // --------------------------------------------------------
    // VERTEX OFFICIAL SAVINGS ACCOUNTS SYSTEM CONTROLLER
    // --------------------------------------------------------
    // Filled from the savings rates in the settings by customer-home.js: { name: { name, apy } }
    const SAVINGS_PLANS = {};

    let activeSavingsPlanId = '';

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
        if (titleEl && plan) titleEl.textContent = plan.name;
        if (subTitleEl) subTitleEl.textContent = 'Send a request';
      } else if (view === 'success') {
        if (titleEl) titleEl.textContent = 'Savings';
        if (subTitleEl) subTitleEl.textContent = 'Sent';
      }

      if (scrollBody) scrollBody.scrollTop = 0;
    }

    function selectSavingsProduct(planId) {
      const plan = SAVINGS_PLANS[planId];
      if (!plan) return;
      activeSavingsPlanId = planId;
      document.getElementById('applyPlanApyBadge').textContent = plan.apy ? plan.apy + '% a year' : 'No interest';
      document.getElementById('growthPlanApy').textContent = plan.apy + '%';
      document.getElementById('savingsDepositLabel').textContent = 'First deposit';
      const dep = document.getElementById('savingsInitialDeposit'); dep.min = 1; dep.value = 1000;
      ['savingsNote', 'kidFullName', 'kidDob', 'voluntaryGoalName'].forEach(i => { document.getElementById(i).value = ''; }); vxApp.mark('savSendErr', false);
      document.getElementById('fieldsKids').style.display = /kid/i.test(plan.name) ? 'flex' : 'none';
      document.getElementById('fieldsVoluntary').style.display = /volunt/i.test(plan.name) ? 'flex' : 'none';
      updateSavingsProjection();
      showSavingsView('apply');
    }

    function vxSavStep(d) {
      const i = document.getElementById('savingsInitialDeposit'); if (!i) return;
      const next = Math.max(1, (parseFloat(i.value) || 0) + d);
      if (d > 0 && next > VX_MAX_PLEDGE) { vxMaxHit(); return; }
      i.value = next;
      updateSavingsProjection();
    }

    function backToSavingsList() {
      showSavingsView('list');
    }



    function updateSavingsProjection() {
      const plan = SAVINGS_PLANS[activeSavingsPlanId];
      if (!plan) return;

      const depInput = document.getElementById('savingsInitialDeposit');
      const P = Math.max(parseFloat(depInput && depInput.value) || 0, 0);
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

    let currentKidRelationship = 'Parent';
    function setGoalTag(goal) {
      const inp = document.getElementById('voluntaryGoalName');
      if (inp) inp.value = goal;
    }
    function setKidRel(btn, rel) {
      currentKidRelationship = rel;
      const parent = btn.parentElement;
      if (parent) {
        parent.querySelectorAll('.savings-goal-tag').forEach(b => b.classList.remove('active'));
      }
      btn.classList.add('active');
    }

    function submitSavingsApplication() {
      const plan = SAVINGS_PLANS[activeSavingsPlanId], amount = parseFloat(document.getElementById('savingsInitialDeposit').value) || 0, kids = /kid/i.test(plan?.name), val = id => document.getElementById(id).value.trim(),
        note = [kids && val('kidFullName') ? `Child: ${val('kidFullName')}${val('kidDob') ? ', born ' + val('kidDob') : ''}, I am the ${currentKidRelationship.toLowerCase()}` : '', /volunt/i.test(plan?.name) && val('voluntaryGoalName') ? 'Goal: ' + val('voluntaryGoalName') : '', val('savingsNote')].filter(Boolean).join('. ');
      if (!plan || !vxApp.mark('savSendErr', !(amount > 0), 'Enter the amount')) return;
      vxApp.busy(document.getElementById('btnSavSend'), 'savSendErr', async () => {
        await vxApp.rpc('write_to_branch', { p_body: `Please open a savings account for me: ${plan.name}. First deposit: ${vxApp.etb(amount)}.${note ? ' Note: ' + note : ''}` });
        const set = { succSavPlanName: plan.name, succSavBeneficiary: appState.member.fullName, succSavApy: plan.apy + '% a year', succSavInitialBal: vxApp.etb(amount) };
        for (const k in set) vxApp.text(k, set[k]);
        showSavingsView('success');
      });
    }


    // --------------------------------------------------------
    // VERTEX OFFICIAL SACCO LOAN FACILITIES (APPLE MINIMALIST)
    // --------------------------------------------------------
    // The products come from Loans in the staff portal; customer-home.js loads them.
    const LOAN_ICON = { 'Personal': 'user', 'Business and investment': 'briefcase', 'Housing': 'home', 'Vehicle': 'truck', 'Professional': 'graduation' };
    let SACCO_LOAN_PRODUCTS = [];
    const loanIcon = (p, size) => `<svg class="vi" width="${size}" height="${size}" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-${p.icon}"/></svg>`;
    const loanBig = n => n >= 1000000 ? +(n / 1000000).toFixed(2) + 'M' : n.toLocaleString();
    const loanEsc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
    const loanSpan = v => { const a = Math.min(...v), b = Math.max(...v); return a === b ? `${a}%` : `${a}–${b}%`; };

    // One level: [months saved, savings %, shares %, largest loan, longest term]. No term means the board sets it.
    function setLoanProducts(list) {
      SACCO_LOAN_PRODUCTS = list.map(p => {
        const L = p.levels, col = i => L.map(l => Number(l[i]) || 0), months = Math.min(...col(0)), sav = col(1), sh = col(2);
        const need = [months && `at least ${months} months of saving`, Math.max(...sav) && `savings of ${loanSpan(sav)}`, Math.max(...sh) && `shares of ${loanSpan(sh)}`].filter(Boolean);
        return {
          id: p.code, title: p.name, category: p.category || 'Loan', levels: L, maxLimit: Math.max(...col(3)),
          icon: LOAN_ICON[p.category] || 'coins',
          rate: Number(p.rate), rateWomen: Number(p.rate_women), myRate: Number(p.my_rate), known: !!p.gender,
          maxMonths: L.some(l => l[4] == null) ? null : Math.max(...col(4)),
          collateral: [p.used_for && `For: ${p.used_for}.`, p.agreed && 'Only for members of an organization that has a loan agreement with us.',
            need.length && `Needs ${need.join(', ')}${/%/.test(need.at(-1)) ? ' of the loan' : ''}, and a guarantee.`,
            p.commission && `A commission of ${p.commission}% also applies.`, L.some(l => l[4] == null) && 'The board sets the longest term.'].filter(Boolean).join(' ')
        };
      }).filter(p => p.maxLimit > 0);
    }
    const loanRateText = p => p.known || p.rateWomen === p.rate ? `${p.myRate}%` : `${p.rateWomen}% women · ${p.rate}% men`;
    // Bigger loans can have a shorter longest term.
    function loanTerms(p, amount) {
      const fit = p.levels.filter(l => Number(l[3]) >= amount), max = fit.some(l => l[4] == null) ? 60 : Math.max(1, ...fit.map(l => Number(l[4])));
      const step = max <= 12 ? Math.ceil(max / 4) : Math.ceil(max / 60) * 12, out = [];
      for (let m = max; m > 0; m -= step) out.unshift(m);
      return out;
    }
    const loanStep = p => p.maxLimit >= 1000000 ? 50000 : p.maxLimit >= 100000 ? 10000 : Math.max(1, Math.round(p.maxLimit / 20));
    function loanMonthly(p, amount, months) {
      const r = p.myRate / 1200, f = Math.pow(1 + r, months);
      return r ? amount * r * f / (f - 1) : amount / months;
    }

    let activeSelectedLoan = null;
    let activeLoanSelectedMonths = 24;
    let activeLoanSelectedAmount = 0;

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
      document.getElementById('loanCatalogCardsContainer').innerHTML = SACCO_LOAN_PRODUCTS.map(p => `
    <button type="button" class="vx-loan" data-loan="${loanEsc(p.id)}" onclick="selectLoanProduct(this.dataset.loan)">
      <span class="vx-loan-ico">${loanIcon(p, 18)}</span>
      <b class="vx-loan-t">${loanEsc(p.title)}</b>
      <span class="vx-loan-rate">${p.myRate}<small>%</small></span>
      <span class="vx-loan-m">Up to ${loanBig(p.maxLimit)}${p.maxMonths ? ` · ${p.maxMonths} mo` : ''}</span>
    </button>`).join('') || '<div style="grid-column:1/-1;padding:16px;text-align:center;font-size:13px">No loan is open at the moment.</div>';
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
        if (subTitleEl) subTitleEl.textContent = `Up to ETB ${loanBig(activeSelectedLoan.maxLimit)}`;
      } else if (view === 'success') {
        if (titleEl) titleEl.textContent = 'Request sent';
        if (subTitleEl) subTitleEl.textContent = 'With your branch';
      }

      if (scrollBody) scrollBody.scrollTop = 0;
    }

    function selectLoanProduct(loanId) {
      const product = SACCO_LOAN_PRODUCTS.find(p => p.id === loanId);
      if (!product) return;
      const step = loanStep(product), slider = document.getElementById('loanAmtSlider');
      activeSelectedLoan = product; activeLoanSelectedMonths = 24;
      activeLoanSelectedAmount = Math.min(product.maxLimit, Math.max(step, Math.round(product.maxLimit / 4 / step) * step));
      vxApp.text('activeLoanCategory', product.category); vxApp.text('docCollateralText', product.collateral);
      slider.min = step; slider.max = product.maxLimit; slider.step = step / 2; slider.value = activeLoanSelectedAmount;
      document.getElementById('loanPurpose').value = ''; vxApp.mark('loanSendErr', false);
      updateLiveLoanCalculation();
      showLoanCatalogView('process');
    }

    function backToLoanCatalog() {
      showLoanCatalogView('catalog');
    }

    function stepLoanAmount(way) {
      if (!activeSelectedLoan) return;
      const step = loanStep(activeSelectedLoan);
      activeLoanSelectedAmount = Math.max(step, Math.min(activeSelectedLoan.maxLimit, activeLoanSelectedAmount + way * step));
      document.getElementById('loanAmtSlider').value = activeLoanSelectedAmount;
      updateLiveLoanCalculation();
    }

    function onLoanSliderChange(val) {
      activeLoanSelectedAmount = parseFloat(val);
      updateLiveLoanCalculation();
    }

    function selectLoanTenureMonths(m) { activeLoanSelectedMonths = m; updateLiveLoanCalculation(); }

    function updateLiveLoanCalculation() {
      if (!activeSelectedLoan) return;
      const P = activeLoanSelectedAmount, terms = loanTerms(activeSelectedLoan, P);
      if (!terms.includes(activeLoanSelectedMonths)) activeLoanSelectedMonths = terms.filter(m => m <= activeLoanSelectedMonths).at(-1) || terms[0];
      const n = activeLoanSelectedMonths, emi = loanMonthly(activeSelectedLoan, P, n);
      document.getElementById('loanTenurePillsContainer').innerHTML = terms.map(m => `<button type="button" class="vx-seg-btn ${m === n ? 'active' : ''}" onclick="selectLoanTenureMonths(${m})">${m}<small>mo</small></button>`).join('');
      document.getElementById('loanAmtDisplay').innerHTML = `<small>ETB</small> ${P.toLocaleString()}`;
      document.getElementById('calcEmiVal').innerHTML = `<small>ETB</small> ${Math.round(emi).toLocaleString()} <small>/ mo</small>`;
      vxApp.text('calcRateLabel', loanRateText(activeSelectedLoan)); vxApp.text('calcTotalPayment', `ETB ${Math.round(emi * n).toLocaleString()}`);
    }

    function submitOfficialLoanApp() {
      const p = activeSelectedLoan, amount = activeLoanSelectedAmount, months = activeLoanSelectedMonths, purpose = document.getElementById('loanPurpose').value.trim();
      if (!p || !vxApp.mark('loanSendErr', purpose.length < 5, 'Write what the loan is for')) return;
      vxPin(`Apply for ${p.title}, ${vxApp.etb(amount, 0)}`, () => vxApp.busy(document.getElementById('btnLoanSend'), 'loanSendErr', async () => {
        const r = await vxApp.rpc('customer_loan_request', { p: { product: p.title, amount, months, purpose } });
        vxApp.text('succLoanRef', 'We are checking it'); vxApp.text('succLoanName', p.title); vxApp.text('succLoanAmt', vxApp.etb(amount, 0));
        vxApp.text('succLoanEmi', `ETB ${Math.round(loanMonthly(p, amount, months)).toLocaleString()} / mo (${months} mo)`);
        const g = document.getElementById('succGuarBtn'), need = (r.notes || []).some(t => /^No guarantee/.test(t)); g.hidden = document.getElementById('succGuar').hidden = !need; g.onclick = () => { closeLoanCatalogModal(); vxLoanGuarantee(r.id); };
        showLoanCatalogView('success'); await vxHome.reload();
      }));
    }

    // --------------------------------------------------------
    // RETURNING MEMBER ACTIONS
    // --------------------------------------------------------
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
      const m = appState.member;
      return (appState.dashboard.activeHeroCard === 'savings' && m.accountNumber) || m.memberNumber || '';
    }
    function refreshHeroAcct() {
      const full = heroAcctFull();
      const num = document.getElementById('dashHeroAcctNum');
      const lbl = document.getElementById('dashHeroAcctLbl');
      if (num) num.textContent = full ? full.slice(0, 3) + ' ••••• ' + full.slice(-4) : '';
      const onShares = document.getElementById('heroTabShares') && document.getElementById('heroTabShares').classList.contains('active');
      if (lbl) lbl.textContent = onShares || !appState.member.accountNumber ? 'Member' : 'A/C';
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
      if (!vxApp.data?.member) return vxAccount.enter();
      setTimeout(initAdCarousel, 300);
      vxHome.paint();
      switchDashTab('home');
      openStepSheet('stepDashboard');
      const scrollContainer = document.getElementById('dashMainScroll');
      if (scrollContainer) scrollContainer.scrollTop = 0;
      document.querySelector('.sacco-dashboard-app')?.classList.remove('non-home');
    }

    // The figures come from my_account(); customer-home.js puts them into appState.
    function refreshDashboardBalances() {
      const d = appState.dashboard, m = appState.member, savings = d.activeHeroCard === 'savings', shares = `${d.sharesCount.toLocaleString()} Share${d.sharesCount === 1 ? '' : 's'}`;
      const money = v => 'ETB ' + Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }), shareValue = money(d.sharesCount * d.sharePrice), text = vxApp.text;
      document.getElementById('heroTabSavings')?.classList.toggle('active', savings);
      document.getElementById('heroTabShares')?.classList.toggle('active', !savings);
      text('dashHeroLabel', savings ? 'Savings Balance' : 'Share capital');
      text('dashHeroBalance', d.isBalanceHidden ? 'ETB ••••••' : savings ? money(d.savingsBalance) : `${shares} · ${shareValue}`);
      text('dashHeroSubText', savings ? m.savingLine : shares);
      text('dashHeroStatusPill', m.state); text('dashHeroMaskedNum', heroAcctFull() ? '•••• ' + heroAcctFull().slice(-4) : '');
      refreshHeroAcct();
      text('dashLoanLimit', d.isBalanceHidden ? 'ETB ••••••' : money(d.loanLimit));
      const mask = (id, off, v) => { const e = document.getElementById(id); if (e) { e.dataset.realVal = v; e.textContent = off ? 'ETB ••••••' : v; } };
      mask('loanTabLimit', loanAmountsHidden, money(d.loanLimit)); mask('loanTabOwed', loanAmountsHidden, money(d.loanBalance)); mask('accSavingsVal', accAmountsHidden, money(d.savingsBalance)); mask('accSharesVal', accAmountsHidden, `${shares} · ${shareValue}`);
      text('divSharesCount', shares); text('divPayoutAmt', shareValue); text('pbName', m.fullName); text('pbNum', m.memberNumber);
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
      const txs = appState.dashboard.transactions, filtered = currentTxFilter === 'all' ? txs : txs.filter(t => t.category === currentTxFilter), e = vxApp.esc;
      const ICON = { shares: ['shares', 'clock'], fee: ['fee', 'card'], loans: ['loan', 'bolt'] };
      container.innerHTML = filtered.map(tx => {
        const [cls, icon] = ICON[tx.category] || ['deposit', 'check'];
        return `
      <div class="sacco-tx-row" data-tx="${e(tx.id)}" onclick="openTxReceipt(this.dataset.tx)">
        <div class="sacco-tx-left">
          <div class="sacco-tx-icon ${cls}">${VXI.icon(icon, 13)}</div>
          <div class="sacco-tx-meta">
            <span class="sacco-tx-title">${e(tx.title)}</span>
            <span class="sacco-tx-sub">${e(tx.time)}${tx.status === 'Completed' ? '' : ' · ' + e(tx.status)}</span>
          </div>
        </div>
        <div class="sacco-tx-right">
          <span class="sacco-tx-amt ${tx.positive ? 'positive' : 'neutral'}">${tx.status !== 'Completed' ? '' : tx.positive ? '+ ' : '- '}ETB ${Number(tx.amount).toLocaleString()}</span>
        </div>
      </div>`;
      }).join('') || `<div style="text-align:center;padding:16px;font-size:12px;color:var(--ink-sub)">${txs.length ? 'Nothing of this kind yet.' : 'No transactions yet.'}</div>`;
    }

    function openTxReceipt(txId) {
      const tx = appState.dashboard.transactions.find(t => t.id === txId);
      if (!tx) return;
      const done = tx.status === 'Completed', text = vxApp.text;
      text('recHead', done ? 'Transaction completed' : tx.status === 'Not accepted' || tx.status === 'Rejected' ? 'Not accepted' + (tx.reason ? ': ' + tx.reason : '') : tx.status);
      text('recAmt', `${done ? (tx.positive ? '+ ' : '- ') : ''}${vxApp.etb(tx.amount)}`);
      text('recTitle', tx.title); text('recId', tx.id); text('recMethod', tx.method); text('recRef', tx.ref); text('recTime', vxApp.day(tx.at, true)); text('recAccount', tx.account);
      const open = document.getElementById('recOpen'); vxApp.hide(open, !done || !tx.receipt); open.dataset.ref = tx.ref;
      document.getElementById('modalReceipt').classList.add('active');
    }
    // The printed receipt of the bank, the same one as at the branch.
    function downloadReceipt() { vxReceipt.open(document.getElementById('recOpen').dataset.ref); }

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

    function openGuarantorModal() {
      const modal = document.getElementById('modalGuarantor');
      if (modal) modal.classList.add('active');
    }

    function closeGuarantorModal() {
      const modal = document.getElementById('modalGuarantor');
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



    // The member pays with the bank or wallet, then sends the reference. Vertex checks it before the balance changes.
    async function openDepositModal(target = 'savings') {
      try { await vxApp.ready(); } catch (e) { return showToast(vxApp.words(e)); }
      const stop = vxHome.cannotPay(target); if (stop) return vxHome.tell(...stop);
      renderCustomDepositTargets();
      selectDepositTarget(target);
      const amtIn = document.getElementById('customDepositAmt');
      amtIn.value = ''; document.getElementById('depFtInput').value = ''; appState.dashboard.depositAmt = 0;
      document.getElementById('depFtErr').classList.remove('show'); vxApp.mark('depSendErr', false);
      document.querySelectorAll('#modalDeposit .sacco-amt-chip').forEach(c => c.classList.remove('active'));
      const shown = document.querySelector('#depositGatewayGrid .gateway-opt.active:not(.vx-off)') || document.querySelector('#depositGatewayGrid .gateway-opt:not(.vx-off)');
      if (shown) shown.click();
      updateDepositButtonText();
      document.getElementById('modalDeposit').classList.add('active');
      setTimeout(() => amtIn.focus(), 350);
    }

    function renderCustomDepositTargets() {
      const tSav = document.getElementById('depTargetSavings'), grid = tSav?.parentElement;
      if (!grid) return;
      grid.querySelectorAll('.custom-dep-target').forEach(el => el.remove());
      CUSTOM_SAVING_ACCOUNTS.filter(a => a.canPay).forEach(acc => {
        const div = document.createElement('div');
        div.className = tSav.className.replace(/ ?active/, '') + ' custom-dep-target'; div.id = 'depTarget_' + acc.id;
        div.onclick = () => selectDepositTarget(acc.id);
        div.innerHTML = `<div class="vx-t-name">${vxApp.esc(acc.name.replace(/\s+Savings?$/i, ''))}</div><div class="vx-t-rate">${vxApp.esc(acc.rateShort)}</div>`;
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

    // No account of Vertex for this bank or wallet yet: the payment runs inside the app (customer-pay.js).
    const paysInside = code => !!code && !VERTEX_BANK_ACCOUNTS[code]?.acc && !!vxApp.settings()?.direct_pay;

    function updateDepositButtonText() {
      if (!window.vxApp) return; // the look scripts call this while the page loads
      const val = parseFloat(document.getElementById('customDepositAmt')?.value) || 0, shares = appState.dashboard.depositTarget === 'shares', price = appState.dashboard.sharePrice;
      const inside = paysInside(selectedGateways.deposit.prefix), chapa = selectedGateways.deposit.prefix === 'CH' || inside;
      vxApp.text('btnDepositText', val ? `${chapa ? 'Pay with ' + vxApp.payName(selectedGateways.deposit.prefix) : 'Send reference'} · ETB ${val.toLocaleString()}` : 'Enter amount');
      vxApp.text('depHow', shares ? `One share is ${vxApp.etb(price, 0)}. Pay for whole shares${chapa ? '' : ', then enter the reference'}.` : inside && selectedGateways.deposit.prefix !== 'CH' ? 'The money goes to your account at once.' : chapa ? 'Pay with a card, Telebirr or a bank app.' : 'Pay to this account first, then enter the reference.');
    }

    const customAmtInput = document.getElementById('customDepositAmt');
    if (customAmtInput) {
      customAmtInput.addEventListener('input', () => { updateDepositButtonText(); vxApp.mark('depSendErr', false); });
    }

    const selectedGateways = {
      reg: { name: 'Telebirr SuperApp', prefix: 'TB' },
      deposit: { name: 'Telebirr SuperApp', prefix: 'TB' }
    };

    // The account of Vertex at this bank. Without a number in Admin, Transactions the payment runs inside the app.
    function payCard(num, copy, acc) { num.textContent = acc || 'Pay here, no number needed'; num.style.fontSize = acc ? '' : '15px'; vxApp.hide(copy, !acc); }

    function selectPaymentGateway(context, name, prefix, btnEl) {
      selectedGateways[context] = { name, prefix };
      document.querySelectorAll(`#${context === 'reg' ? 'regGatewayGrid' : 'depositGatewayGrid'} .gateway-opt`).forEach(b => b.classList.toggle('active', b === btnEl));
      const info = VERTEX_BANK_ACCOUNTS[prefix] || { name: '', acc: '' }, reg = context === 'reg', chapa = prefix === 'CH', off = chapa || !info.acc, none = chapa || !prefix;
      vxApp.hide(reg ? 'bankPayInfoCard' : 'depBankInfoCard', none); payCard(document.getElementById(reg ? 'bankPayAccNum' : 'depBankAccNum'), document.getElementById(reg ? 'btnCopyBankAcc' : 'btnCopyDepAcc'), info.acc); vxApp.hide(reg ? 'regFtInputBox' : 'depFtBox', off); document.getElementById(reg ? 'chapaProgressWrap' : 'depChapaWrap').hidden = !chapa;
      if (reg) { const inside = paysInside(prefix); vxApp.text('btnPayAndActivateText', chapa || inside ? 'Pay with ' + name : 'Continue'); vxApp.text('regPayText', info.acc && !chapa ? 'Pay to this account, then enter the reference.' : 'Choose how you pay.'); } else updateDepositButtonText();
      vxApp.text(context === 'reg' ? 'bankPayName' : 'depBankName', reg ? info.name || name : [name, info.name].filter(Boolean).join(' · '));
    }

    function copyDepBankAcc() {
      const el = document.getElementById('depBankAccNum');
      const btn = document.getElementById('btnCopyDepAcc');
      if (el && navigator.clipboard) navigator.clipboard.writeText(el.textContent.trim()).catch(() => { });
      if (btn) { btn.classList.add('copied'); setTimeout(() => { btn.classList.remove('copied'); }, 1400); }
    }

    function executeDeposit() {
      const box = document.getElementById('customDepositAmt'), amount = parseFloat(box.value) || 0, reference = document.getElementById('depFtInput').value.trim(), target = appState.dashboard.depositTarget, d = appState.dashboard;
      if (!(amount > 0)) return box.focus();
      if (target === 'shares' && !vxApp.mark('depSendErr', Math.round(amount * 100) % Math.round(d.sharePrice * 100) !== 0, `One share is ${vxApp.etb(d.sharePrice, 0)}. Enter the price of whole shares`)) return;
      const code = selectedGateways.deposit.prefix, inside = paysInside(code), chapa = code === 'CH';
      if (!chapa && !inside && !vxApp.mark('depFtErr', reference.replace(/\s/g, '').length < 4)) return;
      const p = { purpose: target === 'shares' ? 'shares' : 'savings', amount, provider: selectedGateways.deposit.prefix, reference };
      if (chapa && !inside) return vxPin(`Deposit ${vxApp.etb(amount, 0)} with Chapa`, () => vxChapa('deposit', p.purpose, amount, () => { closeDepositModal(); vxHome.reload(); }));
      if (p.purpose === 'savings') p.account_id = target === 'savings' ? appState.member.accountId : CUSTOM_SAVING_ACCOUNTS.find(a => a.id === target)?.uid;
      if (inside) return vxPin(`Deposit ${vxApp.etb(amount, 0)} with ${vxApp.payName(code)}`, () => vxPayInside(p, { btn: 'btnDoDeposit', err: 'depSendErr', close: closeDepositModal }));
      vxPin(`Deposit ${vxApp.etb(amount, 0)} via ${selectedGateways.deposit.name}`, () => vxApp.busy(document.getElementById('btnDoDeposit'), 'depSendErr', async () => {
        await vxApp.rpc('send_payment_notice', { p });
        closeDepositModal(); await vxHome.reload();
        vxHome.tell('Reference sent', `Vertex checks your payment of ${vxApp.etb(amount)}. The balance changes after that, and you get a message here.`);
      }));
    }

    // --------------------------------------------------------
    // LOANS
    // --------------------------------------------------------
    function openLoanModal() {
      const range = document.getElementById('loanRangeAmt');
      const limit = vxHome.canBorrow() || vxHome.top();
      if (range) {
        range.max = limit;
        range.min = vxHome.least();
        range.value = Math.min(1500, limit);
      }
      const maxLabel = document.getElementById('calcMaxLimit');
      if (maxLabel) {
        maxLabel.textContent = `${limit.toLocaleString()}`;
        maxLabel.previousElementSibling.textContent = vxHome.least().toLocaleString();
      }
      updateLoanCalc();
      vxApp.text('calcLoanHeadline', vxHome.canBorrow() ? 'Vertex SACCO checks every request' : vxHome.whyNot());
      vxApp.text('calcLoanStep', vxHome.canBorrow() ? vxHome.step() : vxHome.whyNot());
      const modal = document.getElementById('modalLoan');
      if (modal) modal.classList.add('active');
      // The limit may still be on its way right after the sign-in.
      if (!appState.dashboard.credit) vxHome.credit().then(() => { if (appState.dashboard.credit && modal?.classList.contains('active')) openLoanModal(); });
    }

    function closeLoanModal() {
      const modal = document.getElementById('modalLoan');
      if (modal) modal.classList.remove('active');
    }

    function updateLoanCalc() {
      const rangeAmt = document.getElementById('loanRangeAmt');
      const rangeMonths = document.getElementById('loanRangeMonths');
      if (!rangeAmt) return;

      const min = parseFloat(rangeAmt.min) || 500;
      const max = parseFloat(rangeAmt.max) || 3000;
      const amt = parseFloat(rangeAmt.value) || 1000;
      const months = rangeMonths ? (parseInt(rangeMonths.value) || 3) : 3;
      const maxLimit = vxHome.canBorrow() || vxHome.top();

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
      // The same sum as instant_plan() in the database: interest only on what is still owed.
      const inst = appState.dashboard.credit?.instant, rate = inst?.interest_on === false ? 0 : Number(inst?.rate ?? 9.5) / 1200;
      const pay = rate ? amt * rate / (1 - Math.pow(1 + rate, -months)) : amt / months;
      const total = Math.round(pay * months), monthly = Math.round(pay);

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
        // The next window shows the whole plan. Nothing is asked for before that.
        const inst = appState.dashboard.credit?.instant, first = !inst || vxHome.canBorrow() ? '' : inst.reason === 'check' ? 'Add your ID first' : vxHome.whyNot();
        btn.innerHTML = `<span>${first || `See the plan for ETB ${amt.toLocaleString()}`}</span><svg class="vi" width="14" height="14" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><use href="#vi-chev-r"/></svg>`;
      }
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





    // The bank and wallet accounts of Vertex, filled from the settings by customer-account.js.
    const VERTEX_BANK_ACCOUNTS = {};

    function copyBankPayAcc() {
      const el = document.getElementById('bankPayAccNum');
      const btn = document.getElementById('btnCopyBankAcc');
      if (el && navigator.clipboard) navigator.clipboard.writeText(el.textContent.trim()).catch(() => { });
      if (btn) { btn.classList.add('is-copied'); setTimeout(() => { btn.classList.remove('is-copied'); }, 1400); }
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
    function openNotifDrawer() {
      const modal = document.getElementById('modalNotif');
      if (modal) modal.classList.add('active');
    }

    function closeNotifDrawer() {
      const modal = document.getElementById('modalNotif');
      if (modal) modal.classList.remove('active');
    }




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
        profile: { title: 'Member Profile', badge: '' },
        ranking: { title: 'Cooperative Prestige', badge: '' },
        settings: { title: 'Settings', badge: '' },
        about: { title: 'About Vertex & Branches', badge: '' }
      };
      const titleEl = document.getElementById('profSectionTitle');
      const badgeEl = document.getElementById('profSectionBadge');
      if (titleEl && headerTitles[tabName]) titleEl.textContent = headerTitles[tabName].title;
      if (badgeEl && headerTitles[tabName]) { badgeEl.textContent = headerTitles[tabName].badge; vxApp.hide(badgeEl, !badgeEl.textContent); }
    }

    // GPS & GOOGLE MAPS NAVIGATION DISPATCHER
    // Filled by customer-branches.js: { branch id: { lat, lng, name, short, place } }
    const VERTEX_BRANCH_COORDINATES = {};

    function openBranchGps(branchKey) {
      const b = VERTEX_BRANCH_COORDINATES[branchKey];
      if (b) window.open(`https://www.google.com/maps/search/?api=1&query=${b.near ? encodeURIComponent(`${b.name}, ${b.place.split(' · ')[0]}, Ethiopia`) : `${b.lat},${b.lng}`}`, '_blank', 'noopener');
    }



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
  const targets = ['accSavingsVal', 'accSharesVal'];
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
      <div><b style="font-size:15px;color:#111B12">${vxApp.esc(acc.name)}</b><div style="font-size:11px;color:#808D81">${vxApp.esc(acc.id)}</div></div>
      <button type="button" onclick="document.getElementById('manageAccSheet').remove()" style="border:none;background:#F1F1F1;width:28px;height:28px;border-radius:50%;cursor:pointer;font-size:15px">&times;</button>
    </div>
    <div style="display:flex;flex-direction:column;gap:8px">
      ${acc.canPay ? `<button type="button" class="btn-sheet-submit" style="border-radius:9999px" onclick="document.getElementById('manageAccSheet').remove();openDepositModal(CUSTOM_SAVING_ACCOUNTS[${idx}].id)">+ Deposit to Account</button>` : ''}
      <button type="button" onclick="document.getElementById('manageAccSheet').remove();vxHome.askFreeze(CUSTOM_SAVING_ACCOUNTS[${idx}])" style="padding:11px;border-radius:9999px;border:1px solid rgba(127,140,129,.35);background:rgba(127,140,129,.18)!important;color:inherit!important;font-size:12.5px;font-weight:700;cursor:pointer">Ask to freeze this account</button>
      <button type="button" onclick="openCloseAccountForm(${idx})" style="padding:11px;border-radius:9999px;border:1px solid rgba(220,38,38,0.2);background:#FEF2F2;color:#DC2626;font-size:12.5px;font-weight:700;cursor:pointer">Ask to close this account</button>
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
          <div style="font-size:13px;font-weight:700;color:#111B12">${vxApp.esc(a.name)}</div>
          <div style="font-size:10px;color:#1B2D1D;font-weight:600">${vxApp.esc(a.rate)} &bull; ${vxApp.esc(a.id)}</div>
        </div>
        <span style="font-size:9.5px;font-weight:600;padding:2px 8px;border-radius:9999px;background:${a.status === 'Active' ? '#EBF4F2' : '#FEF3C7'};color:${a.status === 'Active' ? '#1B2D1D' : '#92400E'}">${vxApp.esc(a.status)}</span>
      </div>
      <div class="acc-bal-mask" style="font-family:'Space Grotesk';font-size:22px;font-weight:800;color:#111B12;margin-bottom:8px">${accAmountsHidden ? 'ETB ••••••' : 'ETB ' + Number(a.balance).toLocaleString(undefined, { minimumFractionDigits: 2 })}</div>
      <div style="display:flex;justify-content:space-between;align-items:center;font-size:10.5px;color:#808D81;border-top:0.5px solid rgba(0,0,0,0.05);padding-top:8px">
        <span>${vxApp.esc(a.note)}</span>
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
  refreshDashboardBalances();
  const btn = document.getElementById('loanEyeBtn');
  if (btn) btn.style.opacity = loanAmountsHidden ? '0.65' : '1';
  renderMobileLoansList();
}

function loanOwed(ln) { return ln.loaned + (ln.interest || 0); }
function loanLeft(ln) { return Math.max(0, loanOwed(ln) - ln.paid); }

function payMobileLoan(idx) {
  const ln = MOBILE_USER_LOANS[idx];
  if (!ln) return;
  const rem = loanLeft(ln);
  if (rem <= 0) return;
  const banks = vxHome.banks(); if (!banks.length) return vxHome.tell('Repay at your branch', 'Paying a loan back from the app is not open yet. Please pay at your branch.');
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
      <label class="vxp-input"><span>ETB</span><input id="payLoanAmtInp" aria-label="Amount" type="number" inputmode="decimal" value="${Math.min(rem, ln.due || rem)}" min="1" max="${rem}" oninput="syncLoanPay(${rem})"></label>
      <div class="vxp-stats">
        <div><span>Remaining</span><b>ETB ${rem.toLocaleString()}</b></div>
        <div><span>Interest due</span><b>ETB ${(ln.interest || 0).toLocaleString()}</b></div>
        <div><span>After this</span><b id="payLoanAfter"></b></div>
      </div>
    </div>
    <div class="vxr-quick">
      ${[500,1000].filter(v => v < rem).map(v => `<button type="button" data-v="${v}" onclick="setLoanPay(${v},${rem})">${v.toLocaleString()}</button>`).join('')}
      <button type="button" data-v="${rem}" onclick="setLoanPay(${rem},${rem})">Full</button>
    </div>
    <div class="vxr-banks" id="payLoanBankGrid">
      ${banks.map((b, i) => `<button type="button" class="sacco-gw-card vxr-bank ${i ? '' : 'active'}" data-code="${b.code}" onclick="selectLoanPayBank(this)">
        <span class="vxr-logo">${b.logo}</span>
        <span class="vxr-bank-name">${vxApp.esc(b.short)}</span>
      </button>`).join('')}
    </div>
    <div class="vxr-numbox vxp-acc">
      <div><span id="payLoanBankLabel" class="vxp-bank">${vxApp.esc(banks[0].name)}</span><b id="payLoanAccNum" class="vxr-num">${vxApp.esc(banks[0].acc)}</b></div>
      <button type="button" onclick="navigator.clipboard?.writeText(document.getElementById('payLoanAccNum').textContent);if(typeof showToast==='function')showToast('Copied!')" class="vxr-copy" aria-label="Copy account number"><svg class="vi" width="16" height="16" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><use href="#vi-copy"/></svg></button>
    </div>
    <div class="vxr-field"><input id="payLoanFtInp" aria-label="Transaction reference" type="text" placeholder="Transaction ref" autocomplete="off" oninput="syncLoanPay(${rem})"></div>
    <button type="button" id="payLoanBtn" class="vxr-pay" onclick="confirmMobileLoanPay(${idx})">Send reference</button>
    <div class="sheet-err-msg" id="payLoanErr" role="alert"></div>
  </div>`;
  (document.getElementById('phoneStage') || document.body).appendChild(sheet);
  selectLoanPayBank(sheet.querySelector('#payLoanBankGrid .active'));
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
  const code = document.querySelector('#payLoanBankGrid .active')?.dataset.code, chapa = code === 'CH' || paysInside(code);
  btn.disabled = !ok || !ref && !chapa;
  btn.textContent = ok ? chapa ? 'Pay with ' + vxApp.payName(code) : (!ref ? 'Pay first, then enter the reference' : `Send reference · ETB ${v.toLocaleString()}`) : v > rem ? `Maximum is ETB ${rem.toLocaleString()}` : 'Enter an amount';
}

function confirmMobileLoanPay(idx) {
  const ln = MOBILE_USER_LOANS[idx], amount = parseFloat(document.getElementById('payLoanAmtInp').value) || 0, reference = document.getElementById('payLoanFtInp').value.trim();
  const code = document.querySelector('#payLoanBankGrid .active').dataset.code;
  if (ln && amount > 0 && paysInside(code)) return vxPin(`Repay ${vxApp.etb(amount, 0)} with ${vxApp.payName(code)}`, () => vxPayInside({ purpose: 'loan', loan_id: ln.uid, amount, provider: code }, { btn: 'payLoanBtn', err: 'payLoanErr', close: () => document.getElementById('payLoanSheet')?.remove() }));
  if (ln && amount > 0 && code === 'CH') return vxPin(`Repay ${vxApp.etb(amount, 0)} with Chapa`, () => vxChapa('loan', 'loan', amount, () => vxHome.reload()));
  if (!ln || !(amount > 0) || !vxApp.mark('payLoanErr', reference.replace(/\s/g, '').length < 4, 'Enter the reference of your payment')) return;
  vxPin(`Repay ${vxApp.etb(amount, 0)}`, () => vxApp.busy(document.getElementById('payLoanBtn'), 'payLoanErr', async () => {
    await vxApp.rpc('send_payment_notice', { p: { purpose: 'loan', loan_id: ln.uid, amount, provider: code, reference } });
    document.getElementById('payLoanSheet').remove(); await vxHome.reload();
    vxHome.tell('Reference sent', `Vertex checks your payment of ${vxApp.etb(amount)}. The loan changes after that, and you get a message here.`);
  }));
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
  if (!MOBILE_USER_LOANS.length) { box.innerHTML = '<div style="text-align:center;padding:16px;font-size:12px;color:var(--ink-sub)">You have no loan.</div>'; return; }
  const mask = v => loanAmountsHidden ? 'ETB ••••••' : 'ETB ' + v.toLocaleString();
  const today = new Date(); today.setHours(0, 0, 0, 0);
  box.innerHTML = MOBILE_USER_LOANS.map((ln, idx) => {
    const rem = loanLeft(ln);
    const pending = ln.status !== 'Active' && ln.status !== 'Paid off';
    const due = ln.dueDate ? new Date(ln.dueDate + 'T00:00:00') : null;
    const days = due && !isNaN(due) ? Math.round((due - today) / 86400000) : null;
    const date = days === null ? '' : due.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' });
    let tone = '', state = ln.status, when = date ? 'Due ' + date : '';
    if (ln.status === 'Approved') { tone = 'good'; state = 'Approved'; }
    else if (ln.status === 'Not accepted') { tone = 'late'; state = 'Not accepted'; }
    else if (!pending && rem === 0 && ln.toCome) { when = ''; }
    else if (!pending && rem === 0) { tone = 'good'; state = 'Paid off'; when = ''; }
    else if (pending) { tone = 'wait'; state = 'In review'; when = ''; }
    else if (ln.overdue || days < 0 && days !== null) { tone = 'late'; state = 'Overdue'; when = days < 0 ? `${-days} day${days === -1 ? '' : 's'} late` : 'Payment is late'; }
    else if (days !== null) { if (days === 0) when = 'Due today'; }
    const pct = ln.loaned ? Math.min(100, Math.round(ln.paid / loanOwed(ln) * 100)) : 0;
    return `<div class="vxr-ln">
      <div class="vxr-ln-top">
        <div class="vxr-ln-main"><div class="vxr-ln-t">${vxApp.esc(ln.purpose)}</div></div>
        ${tone ? `<span class="vxr-state ${tone}">${state}</span>` : ''}
      </div>
      <div class="vxr-ln-amt">${mask(pending ? ln.loaned : rem)}</div>
      ${ln.stage ? `<div class="vxr-when">${{ branch: 'We are checking your request', manager: 'We are checking your request', finance: 'Approved. The money comes to your account next' }[ln.stage] || ''}</div>` : ''}
      ${ln.note ? `<div class="vxr-when">${vxApp.esc(ln.note)}</div>` : ''}
      ${when && !pending ? `<div class="vxr-when ${tone}">${when}${ln.interest && rem > 0 ? ' · ' + mask(ln.interest) + ' interest' : ''}</div>` : ''}
      ${ln.toCome ? `<div class="vxr-when">${mask(ln.toCome)} will still be paid out to you</div>` : ''}
      ${ln.paid > 0 && rem > 0 ? `<div class="vxr-bar"><i style="width:${loanAmountsHidden ? 0 : pct}%"></i></div>` : ''}
      ${rem > 0 && !pending ? `<button type="button" onclick="payMobileLoan(${idx})" class="btn-sheet-submit vxr-pay">Repay</button>` : ''}
      ${ln.asks ? `<button type="button" class="vxr-plan" onclick="vxLoanGuarantee('${ln.uid}')">Guarantee</button>` : ''}
      ${ln.status === 'Not accepted' ? '' : `<button type="button" class="vxr-plan" onclick="vxLoanPlan(${idx})">Payment dates</button>`}
    </div>`;
  }).join('');
}

function selectLoanPayBank(btn) {
  btn.parentElement.querySelectorAll('button').forEach(b => b.classList.toggle('active', b === btn));
  const b = vxHome.banks().find(x => x.code === btn.dataset.code);
  const full = vxApp.payName(b.code); vxApp.text('payLoanBankLabel', b.name === full ? full : `${full} · ${b.name}`); payCard(document.getElementById('payLoanAccNum'), document.querySelector('#payLoanSheet .vxr-copy'), b.acc);
  const inside = paysInside(b.code); vxApp.hide(document.querySelector('#payLoanSheet .vxp-acc'), b.code === 'CH'); vxApp.hide(document.querySelector('#payLoanSheet .vxr-field'), inside); syncLoanPay(Number(document.getElementById('payLoanAmtInp').max));
}
