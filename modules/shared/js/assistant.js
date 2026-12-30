// The assistant of the staff portal and the customer app: help about the system and the products of Vertex, nothing else.
// It works only after sign-in. It never reads members, balances or payments and it cannot change anything:
// the only thing it asks the database for is assistant_facts(), the public prices and rates from the settings.
(function () {
  'use strict';
  const etb = n => 'ETB ' + Number(n || 0).toLocaleString('en-US', { maximumFractionDigits: 2 });
  const pct = v => Number(v) + '%';

  /* ---------- answers from the settings, the same for staff and customers ---------- */
  const PRODUCTS = [
    ['Savings accounts and interest', 'saving savings account accounts interest rate rates product products compulsory voluntary regular kids time deposit earn yield have offer', f =>
      `Savings accounts and their interest per year:\n${Object.entries(f.savings_rates || {}).map(([k, v]) => `• ${k}: ${pct(v)}`).join('\n')}${f.time_deposit_months ? `\nA time deposit is locked for ${f.time_deposit_months} months.` : ''}`],
    ['Shares and the share price', 'share shares price cost buy purchase capital minimum shareholder', f => `One share costs ${etb(f.share_price)}. A person holds at least ${f.min_shares} shares, which is ${etb(f.share_price * f.min_shares)}.${f.min_shares_institution ? ` A company or institution holds at least ${f.min_shares_institution} shares, which is ${etb(f.share_price * f.min_shares_institution)}, and a mini-SACCO at least ${f.min_shares_mini_sacco}.` : ''}`],
    ['Dividends', 'dividend dividends profit yearly', () => 'Vertex decides the dividend each year. It is paid on approved shares, into the savings account of the member.'],
    ['Loan products and their interest', 'loan loans product products credit borrow interest rate rates offer types have', f => (f.loans || []).length
      ? `Loans and their interest per year:\n${f.loans.map(l => `• ${l.name}: ${pct(l.rate)}${l.rate_women && Number(l.rate_women) !== Number(l.rate) ? ` (women ${pct(l.rate_women)})` : ''}`).join('\n')}` : 'No loan product is open at the moment. Ask your branch.'],
    ['Selling, giving or returning shares', 'sell give transfer return refund leave shares share another member', f => {
      const r = f.share_rules || {};
      return `${r.transfer ? 'A member can sell or give shares to another member.' : 'Shares cannot be moved to another member at the moment.'} ${r.refund ? `Vertex can pay shares back${Number(r.refund_wait) ? ` after a wait of ${r.refund_wait} days` : ''}${Number(r.refund_fee) ? `, and keeps ${pct(r.refund_fee)}` : ''}.` : 'Shares are not paid back at the moment.'} A branch officer writes the request and the branch manager approves it.`;
    }],
    ['Contact Vertex', 'contact phone telephone email call reach address head office', f => [(f.phones || []).length && 'Phone: ' + f.phones.join(', '), f.email && 'Email: ' + f.email].filter(Boolean).join('\n') || 'The contact details are not filled in yet.']
  ];

  /* ---------- how the staff portal works: [title, words people use, answer, page to open] ---------- */
  const STAFF = [
    ['Register a new member', 'register registration new member customer application onboard fayda phone manual', 'Open Member Management, Registration, then New Member Registration. Choose Fayda ID, phone or manual documents, fill in the steps and send it. Another person then checks the ID.', 'pick'],
    ['Register a company or mini-SACCO', 'company companies institution institutions business organization employer mini sacco minisacco partner worker workers employee register', 'Open Member Management, Registration, then Institutions, and press Register an institution. Add the pictures of the licence, the TIN certificate, the authority letter and the ID of the contact person. Another person then checks it. Under Workers you add the people who work there, or register them as new members.', 'regHub'],
    ['Check the ID of a member', 'verify verification check id kyc pending photo signature document duplicate', 'Open Member Management, Registration, and choose Pending Customers. Check ID shows the photo, the signature, the ID scan and possible duplicates. The person who registered the member cannot verify the same member.', 'regHub'],
    ['Change the details of a member', 'change edit correct update details name phone address heir heirs nominee employer wrong member customer', 'Open Member Management, Registration, find the customer, press Inspect and then Change details. After a change of the name, birth date, phone, ID or heirs, another person must check the member again.', 'regHub'],
    ['Members who came from the mobile app', 'which members registered from through mobile app phone source where came', 'Open Member Management, Registration, and choose From the Mobile App. The list shows who registered on their phone and how many still wait for the ID check. Every member list also says where the member registered.', 'regHub'],
    ['Connect a member to the mobile app', 'mobile app connect code link customer login', 'Open the details of the customer and choose Mobile app. After you check the ID, the system gives a code that works once, for 24 hours. In the app the customer presses Log In, then Use a branch code, creates a sign-in and types the code.', 'regHub'],
    ['Open a savings account', 'open create new account savings approve', 'Open Member Management, Account, then New Account. The member must be verified first. Another person approves the account under Pending. Deposits work after that.', 'mod-accounts'],
    ['Monthly savings and who is behind', 'monthly saving savings behind late compulsory plan amount change', 'Open Member Management, Registration, then Monthly Savings. It lists members who are behind. There you can also change the monthly amount of a member, with a reason. A Super Admin sets the rules in Admin, Transactions.', 'regHub'],
    ['See how members perform', 'performance indicator indicators kpi top saver savers growth members saving', 'Open Member Management, Registration, then Member Performance. It shows savings, shares, loans and late payments from the current data. I do not see these figures myself.', 'regHub'],
    ['Record a deposit', 'deposit cash pay in money record post', 'Open Transaction, Deposit. Type the account number, press Lookup, enter the amount and the channel, then post. A deposit above the limit in Admin, Transactions waits for a second person. The receipt opens when the deposit is completed.', 'paymentView'],
    ['Record a withdrawal', 'withdraw withdrawal cash pay out money', 'Open Transaction, Withdraw. Look up the account, enter the amount and request authorization. A second person approves it under Authorize Trxns. The balance changes only then, and the receipt opens.', 'paymentView'],
    ['Transfer between two accounts', 'transfer between accounts move money send', 'Open Transaction, Transfer. Look up the sender and the receiver, enter the amount and post it. Both accounts must be active.', 'paymentView'],
    ['Decide an instant credit request', 'instant credit request approve refuse app loan customer branch general manager finance', 'Open Loan, Customer Loan Requests. The loan officer or the manager of the branch decides first. After that the General Manager decides, and then Finance pays the money. The ID of the member must be checked before.', 'loanView'],
    ['Transfer to many members from a file', 'mass transfer many excel file template salary salaries bulk group payment', 'Open Transaction, Mass Transfer. Download the template, fill in one transfer per row and choose the file. Every row is checked first. Another person approves the file, then all transfers are booked together.', 'paymentView'],
    ['Post with an earlier date', 'back date posting earlier date forgotten yesterday late entry', 'Open Transaction, Back Date Posting. A Super Admin must first set how many days back are possible in Admin, Transactions. Enter the account, day, amount and reason. Another person approves it under Authorize Trxns. Closed periods stay closed.', 'paymentView'],
    ['Approve a waiting transaction', 'approve authorize authorise authorization pending waiting second person checker reject', 'Open Transaction, Authorize Trxns. Check the details, then authorize or reject with a reason. You cannot approve a transaction that you recorded yourself.', 'paymentView'],
    ['Check a payment from the app', 'app payment payments mobile reference notice check accept refuse telebirr bank statement', 'Open Transaction, App Payments. Look for the reference in the bank or wallet statement of Vertex, then accept or refuse the payment. An accepted payment becomes a deposit, and the member gets a message. A Super Admin sets the accounts that members pay into in Admin, Transactions.', 'paymentView'],
    ['Print a receipt', 'receipt print pdf slip proof reprint', 'The receipt opens by itself after every completed payment. To print it again, open Transaction, Transaction, and press Receipt in the row. A payment that still waits has no receipt.', 'paymentView'],
    ['Reverse a wrong transaction', 'reverse reversal wrong mistake cancel undo correct correction error', 'Open Transaction, Transaction, and press Reverse in the row. Write the reason. Another person must approve it. The original stays in the list, marked as reversed.', 'paymentView'],
    ['Register shares', 'share shares buy purchase register approve pending', 'Open Member Management, Share, then Buy Shares. The shares are paid from the savings account of the member and another person approves them under Pending Shares.', 'mod-shares'],
    ['Transfer or refund shares', 'share shares transfer refund sell give gift', 'Open Member Management, Share, Transfers and Refunds. Write the request there. The branch manager approves it.', 'mod-shares'],
    ['Create a loan application', 'loan application apply create request credit new collateral', 'Open Loan, Create Application. Choose the member, the product, the amount and the term. The system shows which conditions of the loan policy are not met. Then the credit committee votes.', 'loanView'],
    ['Credit score and borrowing limit', 'credit score level bronze silver gold points borrowing limit rank rating', 'The score comes from the savings, shares and loans of the member. Open Member Management, Registration, then Member Performance, or open the details of a loan request. It advises the committee and does not decide. A Super Admin sets what counts in Admin, Transactions.', 'regHub'],
    ['Credit committee votes', 'committee vote approve reject credit loan decision', 'Open Loan, Credit Committee. Only committee members vote. When enough members approve, the General Manager approves next, and then Finance pays the loan out. A Super Admin sets the number of votes in Admin, Transactions.', 'loanView'],
    ['Order of a loan: who approves and who pays', 'order step steps general manager approve approval finance loan who after committee', 'First the credit committee votes. Then the General Manager approves. Then Finance pays the loan out. Open Loan, Manager and Finance to see where each loan waits. A Super Admin chooses the General Manager in Admin, Transactions.', 'loanView'],
    ['Pay out a loan or record a repayment', 'loan payout pay disburse disbursement part parts partly repay repayment schedule installment', 'Finance pays out after the General Manager has approved. Open Loan, Manager and Finance, and press Pay out. Pay out everything at once, or enter less to pay it out in parts. Later, Pay Next Part pays the next one, and End Payout stops the rest. Interest counts only on the money already paid out. An active loan also has the repayment and the schedule. The receipt opens after each payment.', 'loanView'],
    ['Write off a loan', 'write off writeoff loss bad debt lost cannot collect recover recovered', 'Open Loan, Loan Performance. Next to a late loan press Write off and give the reason. A branch manager or a Super Admin who did not ask for it approves it there. The member still owes the money, and later payments are recorded under Loan Files.', 'loanView'],
    ['Use savings or shares for a late loan', 'late loan savings shares offset collect guarantor take money very late 90 days', 'Open Loan, Loan Performance and press Use savings or shares next to the loan. The savings of the borrower come first, then the shares. The member gets a message with the day. The General Manager of the branch decides from that day on, and the money pays the loan at once. A Super Admin sets the days, and whether shares can be used, in Admin, Transactions.', 'loanView'],
    ['Use collateral for a late loan', 'collateral property house car sale sell late loan recover owner auction', 'Open Loan, Loan Performance and press Use collateral next to the loan. The system sells nothing. The member gets notice, and then the General Manager agrees with a lowest price. Staff sells the property outside the system, and Finance records the money there. It pays the loan, and what is left over goes back to the owner. A Super Admin sets the days, the notice and the lowest price in Admin, Transactions.', 'loanView'],
    ['Late loans', 'late overdue penalty loan extend warning letter default', 'Open Loan, Loan Performance. It lists late loans, the penalty and the next step of the policy. A manager can extend a loan there.', 'loanView'],
    ['Reports', 'report reports export csv excel statement print', 'Open Reports, choose the report and the dates. You can export it or print it.', 'reportsView'],
    ['Daily report', 'daily report submit approve weekly monthly quarterly yearly department', 'Open Reports, Daily Reports. The system makes your report every day. Check it and submit it; the branch manager approves it. Approved reports are added up by week, month, quarter and year.', 'reportsView'],
    ['Department or branch report', 'department departments branch report leader send head team', 'The leader opens Reports, Daily Reports, approves the reports of the staff and then sends the report of the branch or department. A Super Admin sets up departments and leaders in Admin, Departments.', 'reportsView'],
    ['Daily, monthly and yearly closing', 'closing close day month year end period', 'Open Finance, Closing. A closed period takes no more postings.', 'financeView'],
    ['Record a running cost', 'cost costs expense expenses salary salaries rent bill bills electricity pay spend spending approve', 'Open Finance, Running Costs and press Record a cost. Choose the kind, the amount, who was paid and the receipt number. The branch manager approves it, and the General Manager approves large amounts. To correct an approved cost, open it and press Cancel this cost. A Super Admin changes the kinds of costs on the same page.', 'financeView'],
    ['Late loans by age and money for bad loans', 'aging age provision provisions set aside bad loans doubtful substandard risk portfolio 30 90 days late', 'Open Finance, Bad Loans. Every open loan is in a group by the days it is late, and each group has a percent to set aside. Finance presses Set aside, and the General Manager of the branch approves it. It lowers the profit but moves no money of a member. A Super Admin sets the groups and percentages in Admin, Transactions.', 'financeView'],
    ['Profit, loss and legal reserve', 'profit loss income year result legal reserve surplus set aside', 'Open Finance, Profit Loss. It shows income, costs and profit per financial year, and what is left for dividends. When a year is over, press Set aside for the legal reserve, and a Super Admin approves it. The percentages are set in Admin, Transactions.', 'financeView'],
    ['Savings interest and dividends', 'interest dividend run pay prepare yearly monthly', 'Open Finance, Interest & Dividends. A dividend is for a financial year. Its first month is set in Finance, Closing. One person prepares the run, another person approves it, and then it is paid into the accounts.', 'financeView'],
    ['Claims between branches', 'branch claim claims settle settlement head office', 'Open Transaction, Branch Claims. It shows what branches owe each other and lets you record a settlement.', 'paymentView'],
    ['Find a member or a transaction', 'find search look lookup member customer transaction where', 'Open Search in the menu and type a name, a number or a reference. I cannot look up people or payments for you.', 'searchView'],
    ['Send a message', 'message messages chat notify notification sms announcement', 'Open Messages in the menu to write to colleagues or customers. The bell shows your notifications.', 'inboxView'],
    ['Users, groups and rights', 'user users staff group groups permission permissions right rights role access add employee', 'A Super Admin manages them in Admin, Users and User groups. A right that is missing in your menu was not given to your group.', 'adminView'],
    ['Organization details, stamp and logo', 'organization organisation logo stamp name address tin colour color settings receipt', 'A Super Admin fills them in under Admin, Organization. The receipt uses the logo, the stamp, the address and the TIN from there.', 'adminView'],
    ['Leaving members and heirs', 'leave leaves leaving left end membership resign quit exit die died dead death heir heirs inheritance close refund', 'Open Member Management, Leaving Members and press Record a leaving member. After a death, enter the certificate and the heirs. Different people check savings, loans and money, then the General Manager decides and Finance pays. The member becomes inactive, and Full history still shows everything.', 'regHub'],
    ['Backup of the data', 'backup back up copy save download data lost restore', 'A Super Admin opens Admin, Backup and downloads one file with all data. Do it every week and keep the file in a safe place. The dashboard reminds after seven days.', 'adminView'],
    ['Transaction rules, share price and rates', 'limit limits rule rules settings share price interest rate channel transaction', 'A Super Admin sets them in Admin, Transactions.', 'adminView'],
    ['Sign-ins, devices and the audit log', 'audit log sign login device devices location who did history', 'Open Admin, Audit log. The details of a sign-in show the device and the place. A Super Admin controls devices in Admin, Device access.', 'adminView'],
    ['Working hours and holidays', 'calendar holiday hours open closed branch day', 'Open Admin, Calendar. Holidays and opening hours decide when a branch can work.', 'adminView']
  ];

  /* ---------- how the customer app works ---------- */
  const CUSTOMER = [
    ['Become a member', 'become member join register membership apply application', 'Press Get Started in the app, fill in the steps and make your first payment. The first payment is for your shares, the registration fee and the first month of savings. After it, your shares and your savings account are in the app. Then add your ID number, a picture of your ID, your photo and your signature in the app. Credit, transfers and withdrawals open after your branch has checked them.'],
    ['Become a member as a company or mini-SACCO', 'company institution business organization employer mini sacco minisacco partner workers membership become member join', 'A company or mini-SACCO becomes a member at a branch. Bring the licence or certificate, the TIN certificate, an authority letter and the ID of the contact person. After that the branch can connect the accounts to the app with a code.'],
    ['Connect my existing accounts', 'connect code existing already member link accounts', 'Ask your branch for a mobile app code and bring your ID. The code works once, for 24 hours. In the app press Log In, then Use a branch code.'],
    ['See my balance', 'balance my much money see check account', 'Your balances are on Home, and each account is under Accounts. I cannot see your accounts, so I cannot tell you the amount.'],
    ['See my payments and receipts', 'payment payments receipt transaction transactions history print pdf statement', 'Your payments are listed on Home. Press one to open it, then open the receipt. You can print it or save it as a PDF.'],
    ['Pay in money', 'deposit pay in cash money add telebirr bank send reference save buy share shares repay loan', 'Press Deposit on Home. Choose savings or shares, your bank or wallet and the amount, and enter your PIN. When the payment is confirmed, your balance changes and the receipt is in the app.'],
    ['Send money to another member', 'send transfer money another member person friend', 'Your ID must be checked first. Press Transfer on Home. Find the member by full name, member number, phone or account number. Enter the amount and your PIN. The receipt is in the app.'],
    ['Take out money', 'withdraw withdrawal take out cash', 'Your branch does this for you. Bring your ID. After the payment is completed, the receipt is in the app.'],
    ['Instant credit', 'instant credit quick fast loan limit seconds emergency', 'Press Instant credit on Home. Your ID must be checked first. Choose the amount up to your limit and the months. The app shows the interest, the total and every payment date before you send the request. Your branch approves first, then the General Manager, and then Finance pays the money to your savings account. Your limit follows your score: it rises when you save every month and repay loans on time, and falls when a loan is late. A late loan must be paid first.'],
    ['Open another savings account', 'open new another savings account kids goal voluntary time', 'Open Accounts, then New saving account. Choose the kind, the first deposit and the monthly amount, and enter your PIN.'],
    ['Get a loan', 'loan borrow apply get credit need how', 'Open Loans in the app, choose a loan, the amount and the months, and send the application. The credit committee decides first, then the General Manager, and then Finance pays the money. The answer comes in the app. Your branch may ask you for documents.', null],
    ['Monthly saving', 'monthly saving save behind amount each month', f => `The monthly saving is the amount you save every month.${Number(f.monthly_minimum) ? ` The smallest amount is ${etb(f.monthly_minimum)}.` : ''} Accounts in the app shows if a month is missing. Your branch can change your amount.`],
    ['Ask my branch', 'ask branch message write chat talk officer help support complaint', 'Open the messages in the app and write to your branch. You also find all branches there.'],
    ['My credit score and borrowing limit', 'credit score level bronze silver gold points borrowing limit rank rating raise higher more', 'The score grows when you save every month, own shares and pay loans on time. Open Profile and press Credit score to see each part. A higher level gives a higher borrowing limit. For instant credit, your branch and the General Manager approve the request. For the other loans the credit committee and the General Manager decide.', null],
    ['Password and sign-in', 'password forgot sign login reset change email', 'On the log in page, choose Forgot password. We send a link to your email. Never give your password or a code to anyone, also not to our staff.']
  ];

  /* ---------- finding the answer ---------- */
  const SKIP = new Set('a an the to of in on for is are i do does can how what where when my me we you your please and or it with about tell show want need this that at be was there which'.split(' '));
  const stem = w => w.length > 4 ? w.replace(/(ies)$/, 'y').replace(/(ing|ed|es|s)$/, '') : w.replace(/s$/, '');
  const tokens = t => String(t).toLowerCase().replace(/[^a-z0-9\s]/g, ' ').split(/\s+/).filter(w => w && !SKIP.has(w)).map(stem);

  // A request to do something with money, or a question about a person. The assistant has no access to either; this only gives a clear answer.
  const HOW = /^(so |ok |okay |hi |hello |please |and )*(how|where|what|when|which|who can|why|can (i|we|a|members?|customers?)|explain)\b/i;
  function refused(q, staff) {
    const l = q.toLowerCase().trim();
    const orders = /^(please |can you |could you |now |hey |hi |i want you to |you should )*(transfer|send|pay|deposit|withdraw|post|approve|authori[sz]e|reverse|disburse|reject|refund|give|credit|debit|delete|change|update|register|create|open|buy|sell)\b/i;
    // "Register a member" without a name or a number asks how it is done.
    const general = !/\d/.test(l) && /^\w+ (a|an|new|shares|the password)\b/i.test(l) && !/\b(for|to|of|his|her)\b/i.test(l);
    if (!HOW.test(l) && !general && orders.test(l) && (/\d/.test(l) || /^(please |now |hey |hi )*(can|could) you|i want you to/i.test(l) || /\b(his|her|their|my|account|loan|transaction|member|him|them|it)\b/i.test(l)))
      return 'I cannot make, approve or change a payment or a record. ' + (staff ? 'A person with the right to do it uses the page for it.' : 'Your branch does this for you.');
    const about = /\d{6,}|\b(mem|txn|ln|lnr|vtx|fee|shr)-?\d+|\b\w+['’]s (balance|savings?|account|loans?|transactions?|payments?|phone|details|shares|salary)\b/i.test(q)
      || /\b(balance|savings|transactions?|payments?|statement|phone number|details|history|loans?|shares) (of|for) (member |customer |mr |mrs |ato |w\/ro |the member |the customer )?(?!the\b|a\b|an\b|vertex\b|sacco\b|branch|kids\b|each\b|savings\b|loans\b|members\b|staff\b|women\b|month\b|me\b)[a-z]+/i.test(q) && !HOW.test(l)
      || /\bhow much (does|did|has|is) (?!a share|one share|the (share|interest|minimum)|it\b|share)[a-z]+/i.test(l) || /\b(who (owes|has|paid|is behind|saved|deposited|withdrew)|top savers?\b.*(name|who)|(list|show|name) (of |me )?(all |every |the )*(members|customers)|(cash|daily) summary|summary (of|for) today|today.?s (cash|deposits|transactions))\b/i.test(l);
    if (about) return staff ? 'I have no access to members, balances or transactions, so I cannot tell you that. Use Search, Member Performance or Reports, if your rights include them.'
      : 'I have no access to accounts or payments, not even to yours. Your balances are on Home and under Accounts.';
    return '';
  }

  // Returns { text, go, more }: the answer, a page of the portal to open, and other questions that fit.
  function create(audience) {
    const staff = audience === 'staff', topics = [...(staff ? STAFF : CUSTOMER), ...PRODUCTS].map(([title, words, answer, go]) => ({ title, answer, go, name: new Set(tokens(title)), words: new Set(tokens(words + ' ' + title)) }));
    let facts = null, asked = 0;
    async function load() {
      const { data, error } = await window.vertexSupabase.rpc('assistant_facts');
      if (error) throw new Error(error.code === '42501' ? 'Sign in first. The assistant works only after sign-in.' : 'The assistant cannot be reached now. Please try again later.');
      facts = data; asked = Date.now();
    }
    return {
      starters: (staff ? ['Record a deposit', 'Approve a waiting transaction', 'Create a loan application', 'Savings accounts and interest'] : ['Savings accounts and interest', 'Shares and the share price', 'Loan products and their interest', 'Get a loan']),
      hello: `Hello. I explain how ${staff ? 'this system works' : 'the app works'} and what Vertex offers. I cannot see accounts or payments, and I cannot make a transaction.`,
      load, forget() { facts = null; },
      async ask(q) {
        // Asked again after five minutes, so a session that ended or a changed price is noticed.
        if (!facts || Date.now() - asked > 300000) await load();
        if (/^\W*(hi|hello|hey|help|thanks|thank you)?\W*$/i.test(q) || /\bwhat can you do|who are you|what are you\b/i.test(q)) return { text: this.hello, more: [] };
        const no = refused(q, staff), t = tokens(q);
        const best = topics.map(x => ({ x, n: t.reduce((s, w) => s + (x.name.has(w) ? 2 : x.words.has(w) ? 1 : 0), 0) / Math.sqrt(4 + x.name.size) })).filter(b => b.n > 0).sort((a, b) => b.n - a.n);
        const more = best.slice(no ? 0 : 1, no ? 2 : 3).map(b => b.x.title);
        if (no) return { text: no, more };
        if (!best.length) return { text: `I only know this system and the products of Vertex. Ask me for example: ${topics.slice(0, 3).map(x => x.title.toLowerCase()).join(', ')}.${staff ? '' : ' For anything else, write to your branch.'}`, more: [] };
        const x = best[0].x;
        return { text: typeof x.answer === 'function' ? x.answer(facts) : x.answer, go: x.go, more };
      }
    };
  }
  window.vxAssistant = { create };
})();
