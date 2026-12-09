/* FCC — Claude artifact storage layer.
 * Stands in for supabase-js on top of the artifact `db` capability, so the
 * FCC screens run unchanged. Database rules that live in Postgres
 * (triggers, RPCs, views, guards) are re-implemented here.
 *
 * Integrity design: balances are never stored. Every figure is derived at
 * read time:
 *   account balance = base + Σ transaction effects + Σ Stake update changes
 *   D&C balance     = opening + Σ entries dated on/after the opening date
 * A direct balance set (account edit, statement, opening reset) stores
 * base = typed figure − current effects. Linked D&C bank transactions and
 * the person entries of a Stake update are derived from one stored row, so
 * almost every user action is a single document write.
 */
(() => {
  'use strict';
  const ROOT = 'fcc/v1';
  const TABLES = ['profiles', 'accounts', 'transactions', 'bets', 'trades', 'crypto_trades', 'loans', 'loan_entries',
    'investments', 'investment_lots', 'investment_sales', 'emi_plans', 'emi_schedule', 'rewards', 'goals', 'documents',
    'account_reconciliations', 'cc_statements', 'balance_updates', 'pool_openings', 'opening_resets', 'opening_reset_lines'];
  const DATE_COL = { transactions: 'txn_date', loan_entries: 'entry_date', cc_statements: 'statement_date',
    balance_updates: 'update_date', bets: 'bet_date', trades: 'sell_date', crypto_trades: 'sell_date',
    investment_lots: 'purchase_date', investment_sales: 'sale_date', account_reconciliations: 'reconciliation_date' };
  const LOAN_TYPES = ['loan_out', 'loan_in'];

  const S = {};               // stored rows: table -> Map(id -> row)
  TABLES.forEach(t => { S[t] = new Map(); });
  let V = {};                 // derived rows: table/view -> array
  let DB = null, UID = 'owner', EMAIL = 'Signed in with Claude';
  let STATUS = 'loading';     // loading | ready | offline
  let internal = 0;           // > 0 while an RPC writes (guards skipped, like fcc.books_reset)

  const now = () => new Date().toISOString();
  const today = () => { const d = new Date(); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
  const uuid = () => (crypto.randomUUID ? crypto.randomUUID() : 'id-' + Math.random().toString(36).slice(2) + Date.now().toString(36));
  const r2 = (n) => Math.round((Number(n) + Number.EPSILON) * 100) / 100;
  const num = (v) => (v === null || v === undefined || v === '') ? 0 : Number(v);
  const clone = (o) => JSON.parse(JSON.stringify(o));
  class FccError extends Error {}
  const fail = (m) => { throw new FccError(m); };

  // ------------------------------------------------------------ persistence
  const coll = (t) => DB.collection(`${ROOT}/${t}`);
  async function put(t, row) {
    S[t].set(row.id, row);
    if (DB) await coll(t).doc(row.id).set(clone(row));
  }
  async function del(t, id) {
    S[t].delete(id);
    if (DB) await coll(t).doc(id).delete();
  }

  // ------------------------------------------------------------ derivation
  const profile = () => S.profiles.get(UID) || [...S.profiles.values()][0] || null;
  const booksStart = () => (profile() && profile().books_start) || null;

  function txnDelta(t, acc) {
    const cc = acc.type === 'credit_card', a = num(t.amount);
    let d = 0;
    if (t.account_id === acc.id) {
      switch (t.type) {
        case 'income': case 'investment_sell': case 'loan_in': d += cc ? -a : a; break;
        case 'expense': case 'investment_buy': case 'loan_out': case 'transfer': d += cc ? a : -a; break;
        case 'emi_conversion': case 'emi_principal': d -= a; break;
      }
    }
    if (t.type === 'transfer' && t.to_account_id === acc.id) d += cc ? -a : a;
    return d;
  }

  function derive() {
    const bus = [...S.balance_updates.values()];
    const loansById = new Map([...S.loans.values()].map(l => [l.id, l]));
    // loan entries: stored + those carried inside a Stake update made in the artifact
    const entries = [...S.loan_entries.values()].map(e => ({ ...e }));
    bus.forEach(b => (b.entries || []).forEach((e, i) => entries.push({ ...e, id: `${b.id}~${i}`, user_id: b.user_id, _bu: b.id, created_at: b.created_at, updated_at: b.created_at })));
    entries.forEach(e => { e.transaction_id = e.account_id ? 'lx-' + e.id : null; });
    // linked bank side of double-entry D&C rows
    const loanTxns = entries.filter(e => e.account_id).map(e => {
      const l = loansById.get(e.loan_id);
      return { id: 'lx-' + e.id, user_id: e.user_id, account_id: e.account_id, to_account_id: null,
        type: e.side === 'DR' ? 'loan_out' : 'loan_in', category: 'Debtors & Creditors', amount: num(e.amount),
        txn_date: e.entry_date, note: `${l ? l.counterparty : ''} — ${e.description}`, investment_id: null,
        created_at: e.created_at, updated_at: e.updated_at, _virtual: true };
    });
    const txns = [...S.transactions.values()].map(t => ({ ...t })).concat(loanTxns);

    const accounts = [...S.accounts.values()].map(a => {
      let eff = 0;
      txns.forEach(t => { eff += txnDelta(t, a); });
      bus.forEach(b => { if (b.account_id === a.id) eff += num(b.change); });
      const out = { ...a, balance: r2(num(a.base) + eff), emi_liability: num(a.emi_liability) };
      delete out.base; out._eff = eff;
      return out;
    });

    const loans = [...S.loans.values()].map(l => {
      let net = (l.opening_type === 'creditor' ? -1 : 1) * num(l.opening_balance);
      entries.forEach(e => { if (e.loan_id === l.id && e.entry_date >= l.opening_date) net += (e.side === 'DR' ? 1 : -1) * num(e.amount); });
      net = r2(net);
      return { ...l, balance: Math.abs(net), type: net > 0 ? 'debtor' : net < 0 ? 'creditor' : (l.type || l.opening_type || 'debtor'), _net: net };
    });
    const loanD = new Map(loans.map(l => [l.id, l]));
    const accD = new Map(accounts.map(a => [a.id, a]));

    // VIEW loan_ledger (M024 / M029): entries on/after opening, running balance from the opening
    const ledger = [];
    loans.forEach(l => {
      let run = (l.opening_type === 'creditor' ? -1 : 1) * num(l.opening_balance);
      entries.filter(e => e.loan_id === l.id && e.entry_date >= l.opening_date)
        .sort((a, b) => a.entry_date.localeCompare(b.entry_date) || String(a.created_at).localeCompare(String(b.created_at)) || String(a.id).localeCompare(String(b.id)))
        .forEach(e => {
          run = r2(run + (e.side === 'DR' ? 1 : -1) * num(e.amount));
          const acc = e.account_id ? accD.get(e.account_id) : null;
          ledger.push({ id: e.id, user_id: e.user_id, loan_id: l.id, counterparty: l.counterparty, entry_date: e.entry_date,
            side: e.side, amount: num(e.amount), debit: e.side === 'DR' ? num(e.amount) : null, credit: e.side === 'CR' ? num(e.amount) : null,
            description: e.description, account_id: e.account_id || null, account_name: acc ? acc.name : null,
            transaction_id: e.transaction_id, entry_mode: e.account_id ? 'double' : 'single', running_net: run,
            running_balance: Math.abs(run), running_side: run > 0 ? 'Dr' : run < 0 ? 'Cr' : null, created_at: e.created_at });
        });
    });

    // VIEW pool_positions (M028 / M029)
    const bs = booksStart(), keys = new Map();
    const key = (a, l) => a + '|' + l;
    entries.filter(e => e.pool_account_id && (!bs || e.entry_date >= bs)).forEach(e => {
      const k = key(e.pool_account_id, e.loan_id);
      if (!keys.has(k)) keys.set(k, { account_id: e.pool_account_id, loan_id: e.loan_id, opening: 0, moved: 0 });
      keys.get(k).moved += (e.side === 'CR' ? 1 : -1) * num(e.amount);
    });
    S.pool_openings.forEach(o => {
      const k = key(o.account_id, o.loan_id);
      if (!keys.has(k)) keys.set(k, { account_id: o.account_id, loan_id: o.loan_id, opening: 0, moved: 0 });
      keys.get(k).opening = num(o.amount);
    });
    const positions = [...keys.values()].filter(p => loanD.has(p.loan_id)).map(p => ({ user_id: UID, ...p,
      moved: r2(p.moved), counterparty: loanD.get(p.loan_id).counterparty, position: r2(p.opening + p.moved) }));

    V = {};
    TABLES.forEach(t => { V[t] = [...S[t].values()].map(r => ({ ...r })); });
    V.accounts = accounts; V.loans = loans; V.loan_entries = entries; V.transactions = txns;
    V.loan_ledger = ledger; V.pool_positions = positions;
    return V;
  }
  const dAcc = (id) => derive().accounts.find(a => a.id === id);
  const dLoan = (id) => derive().loans.find(l => l.id === id);
  const effOf = (id) => { const a = dAcc(id); return a ? a._eff : 0; };

  // ------------------------------------------------------------ guards (ported triggers)
  function guardDate(table, row) {
    const col = DATE_COL[table], bs = booksStart();
    if (!col || !bs || internal || !row || !row[col]) return;
    if (String(row[col]) < bs) fail(`Before books start (${bs}). This period is closed: record it on or after ${bs}.`);
  }
  function lastResetAt() {
    const r = [...S.opening_resets.values()].filter(x => !x.undone_at).sort((a, b) => String(b.created_at).localeCompare(String(a.created_at)))[0];
    return r ? r.created_at : null;
  }
  function validateEntry(e, loan) {
    if (!loan) fail('Person not found in Debtors & Creditors.');
    if (loan.is_closed && !internal) fail('This record is settled. Reopen it before changing it.');
    if (!['DR', 'CR'].includes(e.side)) fail('Side must be DR or CR.');
    if (!(num(e.amount) > 0)) fail('Amount must be more than ₹0.');
    if (!String(e.description || '').trim()) fail('Description is required.');
    if (!e.entry_date) fail('Date is required.');
    if (e.entry_date < loan.opening_date) fail(`Entry date can't be before the opening date (${loan.opening_date}).`);
    if (e.account_id) {
      const a = S.accounts.get(e.account_id);
      if (!a || !['bank', 'cash', 'credit_card'].includes(a.type)) fail('Pick a bank, cash or credit-card account.');
    }
  }

  const H = {}; // table hooks: insert(row) / update(old, patch) / remove(old)

  H.profiles = {
    insert: (r) => r,
    update: (o, p) => { if (!internal && 'books_start' in p && p.books_start !== o.books_start) fail('Books start is set only by the opening reset.'); return { ...o, ...p }; },
    remove: () => fail('Profiles cannot be deleted.')
  };

  H.accounts = {
    insert: (r) => {
      const out = { emi_liability: 0, include_in_net_worth: true, update_frequency: 'realtime', is_pool: false, lien_marked: false, ...r };
      out.base = num(r.balance); delete out.balance;
      return out;
    },
    update: (o, p) => {
      const out = { ...o, ...p };
      if ('balance' in p) { out.base = r2(num(p.balance) - effOf(o.id)); }
      delete out.balance;
      return out;
    },
    remove: async (o) => {
      const d = derive();
      if (d.loan_entries.some(e => e.account_id === o.id)) fail('This account is used by Debtors & Creditors entries. Move or delete those entries first.');
      if (d.transactions.some(t => t.to_account_id === o.id && !t._virtual)) fail('This account receives transfers. Delete those transfers first.');
      const bs = booksStart();
      if (bs && d.transactions.some(t => t.account_id === o.id && t.txn_date < bs)) fail('This account has records before books start, so it cannot be deleted.');
      if ([...S.emi_plans.values()].some(p => p.credit_card_account_id === o.id)) fail('This card has EMI plans. Delete them first.');
      internal++;
      try {
        for (const t of [...S.transactions.values()].filter(t => t.account_id === o.id)) await removeRow('transactions', t);
        for (const tb of ['cc_statements', 'balance_updates', 'account_reconciliations', 'pool_openings'])
          for (const r of [...S[tb].values()].filter(r => r.account_id === o.id)) await del(tb, r.id);
      } finally { internal--; }
    }
  };

  H.transactions = {
    insert: (r) => {
      if (LOAN_TYPES.includes(r.type) && !internal) fail('Debtors & Creditors transactions are created from the D&C page.');
      if (!(num(r.amount) > 0)) fail('Amount must be more than ₹0.');
      if (!r.account_id || !S.accounts.has(r.account_id)) fail('Pick an account.');
      return { txn_date: today(), ...r };
    },
    update: (o, p) => {
      if (o._virtual || LOAN_TYPES.includes(o.type) || LOAN_TYPES.includes(p.type)) fail('Debtors & Creditors transactions are managed from the D&C page.');
      const out = { ...o, ...p };
      if (!(num(out.amount) > 0)) fail('Amount must be more than ₹0.');
      return out;
    },
    remove: async (o) => {
      if (o._virtual || LOAN_TYPES.includes(o.type)) fail('Debtors & Creditors transactions are managed from the D&C page.');
      // ON DELETE SET NULL references
      const refs = [['investment_lots', 'transaction_id'], ['investment_sales', 'transaction_id'], ['emi_plans', 'conversion_transaction_id'],
        ['emi_plans', 'processing_fee_transaction_id'], ['emi_schedule', 'principal_transaction_id'], ['emi_schedule', 'interest_transaction_id']];
      for (const [tb, col] of refs) for (const r of [...S[tb].values()].filter(r => r[col] === o.id)) await put(tb, { ...r, [col]: null });
    }
  };

  H.loans = {
    insert: (r) => {
      const out = { is_closed: false, ...r };
      out.opening_balance = r.opening_balance ?? Math.abs(num(r.balance));
      out.opening_type = r.opening_type ?? r.type ?? 'debtor';
      out.opening_date = r.opening_date || today();
      out.type = out.opening_type;
      if (!String(out.counterparty || '').trim()) fail('Name is required.');
      if (num(out.opening_balance) < 0) fail('Opening balance must be ₹0 or more.');
      const bs = booksStart();
      if (bs && !internal && out.opening_date < bs) fail(`Opening date can't be before books start (${bs}).`);
      delete out.balance;
      return out;
    },
    update: (o, p) => {
      const cur = dLoan(o.id);
      const opening = ['opening_balance', 'opening_type', 'opening_date'].some(k => k in p && String(p[k]) !== String(o[k]));
      if (!internal) {
        if (('balance' in p && num(p.balance) !== cur.balance) || ('type' in p && p.type !== cur.type)) {
          if (!opening) fail('The balance is worked out from the opening and the ledger. Change the opening or add an entry.');
        }
        if (o.is_closed && !(p.is_closed === false)) {
          const only = Object.keys(p).every(k => ['notes', 'updated_at'].includes(k));
          if (!only) fail('This record is settled. Reopen it before changing it.');
        }
        if (p.is_closed === true && !o.is_closed && cur._net !== 0) fail('A record can be settled only at ₹0.');
        const bs = booksStart();
        if (opening && bs) {
          const at = lastResetAt();
          if (at && String(o.created_at) <= String(at)) fail('This opening was set at books start and is locked. Add a dated entry instead.');
          if ((p.opening_date || o.opening_date) < bs) fail(`Opening date can't be before books start (${bs}).`);
        }
      }
      const out = { ...o, ...p };
      delete out.balance;
      if ('type' in p && !opening) out.type = o.type;
      if (num(out.opening_balance) < 0) fail('Opening balance must be ₹0 or more.');
      return out;
    },
    remove: async (o) => {
      const bs = booksStart(), d = derive();
      if (bs && !internal && d.loan_entries.some(e => e.loan_id === o.id && e.entry_date < bs)) fail('This person has records before books start, so they cannot be deleted.');
      if (d.loan_entries.some(e => e.loan_id === o.id && e._bu)) fail('This person is part of Stake updates, so they cannot be deleted.');
      for (const e of [...S.loan_entries.values()].filter(e => e.loan_id === o.id)) await del('loan_entries', e.id);
      for (const po of [...S.pool_openings.values()].filter(x => x.loan_id === o.id)) await del('pool_openings', po.id);
    }
  };

  H.loan_entries = {
    insert: (r) => {
      const out = { ...r, account_id: r.account_id || null, pool_account_id: r.pool_account_id || null };
      delete out.transaction_id;
      validateEntry(out, S.loans.get(out.loan_id));
      return out;
    },
    update: (o, p) => {
      if (o._bu) fail('This entry is part of a Stake update and cannot be edited here.');
      const out = { ...o, ...p };
      delete out.transaction_id;
      if ('account_id' in p) out.account_id = p.account_id || null;
      validateEntry(out, S.loans.get(out.loan_id));
      return out;
    },
    remove: (o) => {
      if (o._bu) fail('This entry is part of a Stake update and cannot be deleted here.');
      const l = S.loans.get(o.loan_id);
      if (l && l.is_closed && !internal) fail('This record is settled. Reopen it before changing it.');
    }
  };

  H.cc_statements = {
    insert: (r) => {
      const a = S.accounts.get(r.account_id);
      if (!a || a.type !== 'credit_card') fail('Statements are for credit cards only.');
      if ([...S.cc_statements.values()].some(x => x.account_id === r.account_id && x.statement_date === r.statement_date))
        fail('duplicate key value violates unique constraint "cc_statements_one_per_date"');
      if (num(r.non_emi_balance) < 0 || num(r.emi_liability) < 0) fail('Amounts must be ₹0 or more.');
      return r;
    },
    after: async (r) => {
      const later = [...S.cc_statements.values()].some(x => x.account_id === r.account_id && x.id !== r.id && x.statement_date > r.statement_date);
      if (later) return;
      const a = S.accounts.get(r.account_id);
      await put('accounts', { ...a, base: r2(num(r.non_emi_balance) - effOf(a.id)), emi_liability: num(r.emi_liability), updated_at: now() });
    },
    update: () => fail('Statements cannot be edited. Delete it and enter it again.'),
    remove: () => {}
  };

  H.balance_updates = {
    insert: () => { if (!internal) fail('Use the Stake page to record updates.'); },
    update: () => fail('Stake history cannot be edited.'),
    remove: () => { if (!internal) fail('Stake history cannot be deleted.'); }
  };
  H.pool_openings = {
    insert: (r) => { if (booksStart() && !internal) fail('Stake openings are fixed at books start.'); return { as_of: null, ...r }; },
    update: (o, p) => { if (booksStart() && !internal) fail('Stake openings are fixed at books start.'); return { ...o, ...p }; },
    remove: () => { if (booksStart() && !internal) fail('Stake openings are fixed at books start.'); }
  };
  H.opening_resets = { insert: () => { if (!internal) fail('Use Settings → Opening Balances.'); }, update: () => { if (!internal) fail('The opening record cannot be changed.'); }, remove: () => fail('The opening record cannot be deleted.') };
  H.opening_reset_lines = H.opening_resets;
  H.investments = { remove: async (o) => {
    for (const tb of ['investment_lots', 'investment_sales']) for (const r of [...S[tb].values()].filter(r => r.investment_id === o.id)) await del(tb, r.id);
  } };
  H.emi_plans = { remove: async (o) => {
    for (const r of [...S.emi_schedule.values()].filter(r => r.emi_plan_id === o.id)) await del('emi_schedule', r.id);
  } };

  // ------------------------------------------------------------ write paths
  async function insertRow(table, input) {
    if (!S[table]) fail(`Unknown table ${table}`);
    const ts = now();
    let row = { id: uuid(), user_id: UID, created_at: ts, updated_at: ts, ...clone(input) };
    if (table === 'profiles') row.id = input.id || UID;
    guardDate(table, row);
    const h = H[table];
    if (h && h.insert) { const r = h.insert(row); if (r) row = r; }
    await put(table, row);
    if (h && h.after) await h.after(row);
    return row;
  }
  async function updateRow(table, derivedRow, patch) {
    const stored = S[table].get(derivedRow.id);
    const old = stored ? { ...stored } : { ...derivedRow };
    guardDate(table, derivedRow);
    const h = H[table];
    let row;
    if (h && h.update) row = h.update(derivedRow._virtual || derivedRow._bu ? derivedRow : { ...old, _cur: undefined }, clone(patch));
    if (!row) row = { ...old, ...clone(patch) };
    delete row._cur;
    row.updated_at = now();
    guardDate(table, row);
    if (!stored) fail('This row cannot be changed here.');
    await put(table, row);
    return row;
  }
  async function removeRow(table, derivedRow) {
    guardDate(table, derivedRow);
    const h = H[table];
    if (h && h.remove) await h.remove(derivedRow);
    if (S[table].has(derivedRow.id)) await del(table, derivedRow.id);
    else if (!internal) fail('This row cannot be deleted here.');
  }

  // ------------------------------------------------------------ query builder
  const FK = { 'accounts!transactions_account_id_fkey': 'account_id', 'accounts!transactions_to_account_id_fkey': 'to_account_id' };
  function parseSelect(sel) {
    const parts = [], embeds = [];
    let depth = 0, cur = '';
    for (const ch of String(sel || '*')) {
      if (ch === '(') depth++; if (ch === ')') depth--;
      if (ch === ',' && depth === 0) { parts.push(cur.trim()); cur = ''; } else cur += ch;
    }
    if (cur.trim()) parts.push(cur.trim());
    parts.forEach(p => {
      const m = p.match(/^(?:(\w+):)?([\w!]+)\((.*)\)$/);
      if (m) {
        const [, alias, target, cols] = m, table = target.split('!')[0];
        const col = FK[target] || (table.replace(/s$/, '') + '_id');
        embeds.push({ key: alias || table, table, col, cols: cols.split(',').map(c => c.trim()) });
      }
    });
    return embeds;
  }
  const cmp = (a, b) => (a === b ? 0 : a === null || a === undefined ? 1 : b === null || b === undefined ? -1 : (typeof a === 'number' && typeof b === 'number') ? a - b : String(a).localeCompare(String(b)));
  const likeRe = (p) => new RegExp('^' + String(p).replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/%/g, '.*').replace(/_/g, '.') + '$', 'i');
  function test(row, f) {
    const v = row[f.col];
    switch (f.op) {
      case 'eq': return v === f.val || (v !== null && v !== undefined && f.val !== null && String(v) === String(f.val));
      case 'neq': return !(v === f.val || String(v) === String(f.val));
      case 'gt': return v !== null && v !== undefined && cmp(v, f.val) > 0;
      case 'gte': return v !== null && v !== undefined && cmp(v, f.val) >= 0;
      case 'lt': return v !== null && v !== undefined && cmp(v, f.val) < 0;
      case 'lte': return v !== null && v !== undefined && cmp(v, f.val) <= 0;
      case 'in': return (f.val || []).some(x => String(x) === String(v));
      case 'is': return f.val === null ? (v === null || v === undefined) : v === f.val;
      case 'ilike': return v !== null && v !== undefined && likeRe(f.val).test(String(v));
      case 'like': return v !== null && v !== undefined && new RegExp(likeRe(f.val).source).test(String(v));
      case 'or': return f.val.some(g => test(row, g));
    }
    return true;
  }
  function parseOr(s) {
    return String(s).split(',').map(x => { const [col, op, ...rest] = x.split('.'); return { col, op, val: rest.join('.') }; });
  }

  function from(table) {
    const q = { op: 'select', filters: [], orders: [], lim: null, payload: null, sel: '*', single: null, opts: {} };
    const api = {
      select(sel, opts) { if (q.op === 'select') q.sel = sel || '*'; else q.returning = true; q.opts = opts || {}; return api; },
      insert(p) { q.op = 'insert'; q.payload = p; return api; },
      upsert(p, o) { q.op = 'upsert'; q.payload = p; q.conflict = (o && o.onConflict) || 'id'; return api; },
      update(p) { q.op = 'update'; q.payload = p; return api; },
      delete() { q.op = 'delete'; return api; },
      or(s) { q.filters.push({ op: 'or', val: parseOr(s) }); return api; },
      order(col, o) { q.orders.push({ col, asc: !(o && o.ascending === false) }); return api; },
      limit(n) { q.lim = n; return api; },
      range(a, b) { q.rng = [a, b]; return api; },
      single() { q.single = 'one'; return api; },
      maybeSingle() { q.single = 'maybe'; return api; },
      then(res, rej) { return run().then(res, rej); }
    };
    ['eq', 'neq', 'gt', 'gte', 'lt', 'lte', 'in', 'is', 'ilike', 'like'].forEach(op => { api[op] = (col, val) => { q.filters.push({ op, col, val }); return api; }; });
    api.filter = (col, op, val) => { q.filters.push({ op, col, val }); return api; };
    api.match = (o) => { Object.entries(o).forEach(([col, val]) => q.filters.push({ op: 'eq', col, val })); return api; };

    const select = () => {
      const d = derive();
      let rows = (d[table] || []).filter(r => q.filters.every(f => test(r, f)));
      if (q.orders.length) rows.sort((a, b) => { for (const o of q.orders) { const c = cmp(a[o.col], b[o.col]); if (c) return o.asc ? c : -c; } return 0; });
      if (q.rng) rows = rows.slice(q.rng[0], q.rng[1] + 1);
      if (q.lim !== null) rows = rows.slice(0, q.lim);
      const embeds = parseSelect(q.sel);
      return rows.map(r => {
        const o = { ...r }; delete o._eff; delete o._net; delete o._virtual; delete o._bu;
        embeds.forEach(e => { const t = (d[e.table] || []).find(x => x.id === r[e.col]); o[e.key] = t ? { ...t } : null; });
        return o;
      });
    };
    const shape = (rows) => {
      if (q.opts && q.opts.head) return { data: null, error: null, count: rows.length };
      if (q.single === 'one') return rows.length === 1 ? { data: rows[0], error: null } : { data: null, error: { message: 'JSON object requested, multiple (or no) rows returned', code: 'PGRST116' } };
      if (q.single === 'maybe') return rows.length <= 1 ? { data: rows[0] || null, error: null } : { data: null, error: { message: 'JSON object requested, multiple rows returned' } };
      return { data: rows, error: null, count: q.opts && q.opts.count ? rows.length : null };
    };
    async function run() {
      try {
        await ready;
        if (STATUS !== 'ready') fail('FCC storage is not available in this view. Open the artifact on claude.ai while signed in.');
        if (q.op === 'select') return shape(select());
        if (['loan_ledger', 'pool_positions'].includes(table)) fail('Views are read-only.');
        let out = [];
        if (q.op === 'insert') {
          for (const p of [].concat(q.payload)) out.push(await insertRow(table, p));
        } else if (q.op === 'upsert') {
          const cols = q.conflict.split(',').map(s => s.trim());
          for (const p of [].concat(q.payload)) {
            const ex = [...S[table].values()].find(r => cols.every(c => String(r[c]) === String(p[c])));
            out.push(ex ? await updateRow(table, derive()[table].find(r => r.id === ex.id) || ex, p) : await insertRow(table, p));
          }
        } else if (q.op === 'update') {
          const targets = select();
          for (const t of targets) out.push(await updateRow(table, derive()[table].find(r => r.id === t.id) || t, q.payload));
        } else if (q.op === 'delete') {
          const targets = (derive()[table] || []).filter(r => q.filters.every(f => test(r, f)));
          for (const t of targets) await removeRow(table, t);
          out = targets;
        }
        const d = derive();
        const rows = out.map(r => { const x = (d[table] || []).find(y => y.id === r.id) || r; const o = { ...x }; delete o._eff; delete o._net; delete o._virtual; delete o._bu; delete o.base; return o; });
        if (q.single) return shape(rows);
        return { data: q.returning ? rows : rows, error: null };
      } catch (e) {
        if (!(e instanceof FccError)) console.error(e);
        return { data: null, error: { message: e.message || String(e) } };
      }
    }
    return api;
  }

  // ------------------------------------------------------------ RPCs
  async function ensurePerson(loanId, name, date) {
    if (loanId) {
      const l = S.loans.get(loanId);
      if (!l) fail('Person not found in Debtors & Creditors.');
      return l;
    }
    const n = String(name || '').trim();
    if (!n) fail('Pick a person or type a new name.');
    return insertRow('loans', { type: 'debtor', counterparty: n, opening_balance: 0, opening_type: 'debtor', opening_date: date });
  }

  const RPC = {
    async apply_balance_update(a) {
      const p_new = num(a.p_new_balance);
      if (a.p_new_balance === null || a.p_new_balance === undefined || p_new < 0) fail('New balance must be ₹0 or more.');
      if (!a.p_date) fail('Date is required.');
      const acc = dAcc(a.p_account_id);
      if (!acc) fail('Account not found.');
      if (acc.type === 'credit_card') fail('Use Credit Cards → Update From Statement for cards.');
      guardDate('balance_updates', { update_date: a.p_date });
      const splits = [].concat(a.p_splits || []);
      for (const s of splits) {
        if (!(num(s.amount) > 0)) fail("Each person's amount must be more than ₹0.");
        if (!['won', 'lost'].includes(s.result)) fail('Result must be won or lost.');
      }
      internal++;
      try {
        let others = 0; const out = [], entries = [];
        const note = String(a.p_note || '').trim();
        for (const s of splits) {
          const l = await ensurePerson(s.loan_id || null, s.counterparty, a.p_date);
          if (a.p_date < l.opening_date) fail(`${l.counterparty}: date can't be before their opening date (${l.opening_date}).`);
          if (l.is_closed) fail(`${l.counterparty} is settled. Reopen them first.`);
          const amt = num(s.amount);
          entries.push({ loan_id: l.id, entry_date: a.p_date, side: s.result === 'won' ? 'CR' : 'DR', amount: amt, account_id: null,
            description: `Stake ${s.result === 'won' ? 'win' : 'loss'} on ${acc.name}${note ? ' — ' + note : ''}`, pool_account_id: acc.is_pool ? acc.id : null });
          others += s.result === 'won' ? amt : -amt;
          out.push({ loan_id: l.id, counterparty: l.counterparty, result: s.result, amount: amt });
        }
        const change = r2(p_new - acc.balance);
        const row = await insertRow('balance_updates', { account_id: acc.id, update_date: a.p_date, old_balance: acc.balance, new_balance: p_new,
          change, others_share: r2(others), own_share: r2(change - others), splits: out, note: note || null, kind: 'result', entries });
        return row.id;
      } finally { internal--; }
    },

    async pool_movement(a) {
      if (!['pay_in', 'pay_out'].includes(a.p_kind)) fail('Kind must be pay_in or pay_out.');
      const amt = num(a.p_amount);
      if (!(amt > 0)) fail('Amount must be more than ₹0.');
      if (!a.p_date) fail('Date is required.');
      const acc = dAcc(a.p_account_id);
      if (!acc || !acc.is_pool) fail('Stake pool account not found.');
      guardDate('balance_updates', { update_date: a.p_date });
      let bank = null;
      if (a.p_kind === 'pay_out') {
        bank = S.accounts.get(a.p_bank_account_id);
        if (!bank || !['bank', 'cash', 'credit_card'].includes(bank.type)) fail('Pick the bank / cash account you paid from.');
      }
      internal++;
      try {
        const l = await ensurePerson(a.p_loan_id || null, a.p_counterparty, a.p_date);
        if (a.p_date < l.opening_date) fail(`${l.counterparty}: date can't be before their opening date (${l.opening_date}).`);
        if (l.is_closed) fail(`${l.counterparty} is settled. Reopen them first.`);
        const note = String(a.p_note || '').trim();
        const desc = (a.p_kind === 'pay_in' ? 'Stake pay-in to ' : 'Stake pay-out from ') + acc.name + (note ? ' — ' + note : '');
        const change = a.p_kind === 'pay_in' ? amt : 0;
        const row = await insertRow('balance_updates', { account_id: acc.id, update_date: a.p_date, old_balance: acc.balance,
          new_balance: r2(acc.balance + change), change, others_share: a.p_kind === 'pay_in' ? amt : -amt, own_share: 0,
          splits: [{ loan_id: l.id, counterparty: l.counterparty, result: a.p_kind, amount: amt }], note: note || null, kind: a.p_kind,
          entries: [{ loan_id: l.id, entry_date: a.p_date, side: a.p_kind === 'pay_in' ? 'CR' : 'DR', amount: amt, description: desc,
            account_id: bank ? bank.id : null, pool_account_id: acc.id }] });
        return row.id;
      } finally { internal--; }
    },

    async apply_opening_reset(a) {
      const bsDate = a.p_books_start;
      if (!bsDate) fail('Pick the books start date.');
      if (booksStart()) fail(`Books already started on ${booksStart()}.`);
      const d0 = derive();
      for (const [tb, col] of Object.entries(DATE_COL)) {
        if ((d0[tb] || []).some(r => r[col] && String(r[col]) >= bsDate)) fail(`There are already records dated on or after ${bsDate} (${tb.replace('_', ' ')}). Remove them, save the opening, then enter them again.`);
      }
      const nw = (d) => r2(d.accounts.filter(x => x.include_in_net_worth).reduce((s, x) => s + (x.type === 'credit_card' ? -(x.balance + num(x.emi_liability)) : x.balance), 0)
        + d.loans.filter(l => !l.is_closed).reduce((s, l) => s + l._net, 0));
      const before = nw(d0);
      const lines = [].concat(a.p_lines || []);
      const want = { acc: new Map(), loan: new Map(), pool: new Map() };
      lines.forEach(ln => {
        if (ln.entity === 'account' || ln.entity === 'card') want.acc.set(ln.id, ln);
        else if (ln.entity === 'loan') want.loan.set(ln.id, ln);
        else if (ln.entity === 'pool_position') want.pool.set(ln.pool_account_id + '|' + ln.id, ln);
      });
      // expected NW and over-allocation check before anything is written
      let expected = 0;
      d0.accounts.forEach(x => {
        const ln = want.acc.get(x.id);
        const v = ln ? num(ln.value) : x.balance, e = ln && x.type === 'credit_card' ? num(ln.extra) : num(x.emi_liability);
        if (x.include_in_net_worth) expected += x.type === 'credit_card' ? -(v + e) : v;
      });
      d0.loans.filter(l => !l.is_closed).forEach(l => { const ln = want.loan.get(l.id); expected += ln ? num(ln.value) : l._net; });
      expected = r2(expected);
      const pools = d0.accounts.filter(x => x.is_pool);
      const poolTargets = [];
      pools.forEach(pa => {
        const total = want.acc.has(pa.id) ? num(want.acc.get(pa.id).value) : pa.balance;
        const keys = new Set(d0.pool_positions.filter(p => p.account_id === pa.id).map(p => p.loan_id));
        lines.filter(l => l.entity === 'pool_position' && l.pool_account_id === pa.id).forEach(l => keys.add(l.id));
        let others = 0;
        keys.forEach(lid => {
          const ln = want.pool.get(pa.id + '|' + lid);
          const cur = (d0.pool_positions.find(p => p.account_id === pa.id && p.loan_id === lid) || { position: 0 }).position;
          const v = ln ? num(ln.value) : cur;
          others += v; poolTargets.push({ pa, lid, v, cur });
        });
        if (r2(others) > total) fail(`${pa.name}: other people's money (₹${r2(others)}) is more than the balance (₹${total}).`);
      });

      internal++;
      try {
        const audit = [], ts = now(), resetId = uuid();
        for (const x of d0.accounts) {
          const ln = want.acc.get(x.id);
          const nv = ln ? num(ln.value) : x.balance, ne = x.type === 'credit_card' ? (ln ? num(ln.extra) : num(x.emi_liability)) : null;
          audit.push({ entity: x.type === 'credit_card' ? 'card' : 'account', entity_id: x.id, label: x.name, old_value: x.balance, new_value: nv,
            old_extra: x.type === 'credit_card' ? num(x.emi_liability) : null, new_extra: ne, old_state: { base: S.accounts.get(x.id).base, emi_liability: num(x.emi_liability) },
            changed: nv !== x.balance || (ne !== null && ne !== num(x.emi_liability)) });
          const st = S.accounts.get(x.id);
          await put('accounts', { ...st, base: r2(nv - x._eff), emi_liability: ne === null ? num(st.emi_liability) : ne, updated_at: ts });
        }
        for (const l of d0.loans) {
          const ln = want.loan.get(l.id);
          const nv = l.is_closed ? 0 : (ln ? num(ln.value) : l._net);
          const st = S.loans.get(l.id);
          audit.push({ entity: 'loan', entity_id: l.id, label: l.counterparty, old_value: l._net, new_value: nv, old_extra: null, new_extra: null,
            old_state: { opening_balance: st.opening_balance, opening_type: st.opening_type, opening_date: st.opening_date }, changed: nv !== l._net });
          await put('loans', { ...st, opening_balance: Math.abs(nv), opening_type: nv < 0 ? 'creditor' : nv > 0 ? 'debtor' : st.opening_type, opening_date: bsDate, updated_at: ts });
        }
        for (const t of poolTargets) {
          const ex = [...S.pool_openings.values()].find(o => o.account_id === t.pa.id && o.loan_id === t.lid);
          audit.push({ entity: 'pool_position', entity_id: t.lid, pool_account_id: t.pa.id, label: (S.loans.get(t.lid) || {}).counterparty || '',
            old_value: t.cur, new_value: t.v, old_extra: null, new_extra: null, old_state: ex ? { amount: ex.amount, as_of: ex.as_of || null } : null, changed: t.v !== t.cur });
          if (ex) await put('pool_openings', { ...ex, amount: t.v, as_of: bsDate, updated_at: ts });
          else await put('pool_openings', { id: uuid(), user_id: UID, account_id: t.pa.id, loan_id: t.lid, amount: t.v, as_of: bsDate, created_at: ts, updated_at: ts });
        }
        const prof = profile() || { id: UID, created_at: ts };
        await put('profiles', { ...prof, books_start: bsDate, updated_at: ts });
        const after = nw(derive());
        if (Math.abs(after - expected) > 0.009) fail(`Net Worth check failed (expected ${expected}, got ${after}). Nothing should be relied on: reload and contact support.`);
        await put('opening_resets', { id: resetId, user_id: UID, books_start: bsDate, net_worth_before: before, net_worth_after: after, note: a.p_note || null, created_at: ts, undone_at: null });
        for (const ln of audit) await put('opening_reset_lines', { id: uuid(), reset_id: resetId, user_id: UID, created_at: ts, pool_account_id: null, ...ln });
        return resetId;
      } finally { internal--; }
    },

    async create_emi_plan(a) {
      const card = S.accounts.get(a.p_card_id);
      if (!card || card.type !== 'credit_card') fail('Pick a credit card.');
      internal++;
      try {
        const conv = await insertRow('transactions', { account_id: card.id, type: 'emi_conversion', category: 'EMI Conversion', amount: num(a.p_original_amount),
          txn_date: a.p_conversion_date, note: `EMI conversion — ${a.p_description}` });
        let fee = null;
        const feeTotal = r2(num(a.p_processing_fee) * (1 + num(a.p_gst_rate) / 100));
        if (feeTotal > 0) fee = await insertRow('transactions', { account_id: card.id, type: 'expense', category: 'EMI Processing Fee', amount: feeTotal,
          txn_date: a.p_conversion_date, note: `EMI processing fee + GST — ${a.p_description}` });
        const plan = await insertRow('emi_plans', { description: a.p_description, merchant: a.p_merchant, credit_card_account_id: card.id,
          original_amount: num(a.p_original_amount), conversion_date: a.p_conversion_date, tenure_months: a.p_tenure, interest_rate: num(a.p_interest_rate),
          monthly_emi: num(a.p_monthly_emi), processing_fee: num(a.p_processing_fee), gst_rate: num(a.p_gst_rate), first_emi_date: a.p_first_emi_date,
          status: 'active', notes: a.p_notes, conversion_transaction_id: conv.id, processing_fee_transaction_id: fee ? fee.id : null });
        const sched = typeof a.p_schedule === 'string' ? JSON.parse(a.p_schedule) : (a.p_schedule || []);
        for (const s of sched) await insertRow('emi_schedule', { ...s, emi_plan_id: plan.id, payment_status: 'pending', paid_date: null,
          principal_transaction_id: null, interest_transaction_id: null });
        return plan.id;
      } finally { internal--; }
    },

    async record_emi_payment(a) {
      const row = S.emi_schedule.get(a.p_schedule_id), plan = S.emi_plans.get(a.p_plan_id);
      if (!row || !plan) fail('Instalment not found.');
      if (row.payment_status !== 'pending') fail('This instalment is not pending.');
      const acc = S.accounts.get(a.p_paying_account_id);
      if (!acc) fail('Pick the paying account.');
      guardDate('transactions', { txn_date: a.p_paid_date });
      internal++;
      try {
        const p = await insertRow('transactions', { account_id: acc.id, type: 'emi_principal', category: 'EMI Principal', amount: num(row.principal_component),
          txn_date: a.p_paid_date, note: `EMI #${row.installment_number} principal — ${plan.description}` });
        const ig = r2(num(row.interest_component) + num(row.gst_component));
        const i = ig > 0 ? await insertRow('transactions', { account_id: acc.id, type: 'expense', category: 'EMI Interest', amount: ig,
          txn_date: a.p_paid_date, note: `EMI #${row.installment_number} interest + GST — ${plan.description}` }) : null;
        await put('emi_schedule', { ...row, payment_status: 'paid', paid_date: a.p_paid_date, principal_transaction_id: p.id, interest_transaction_id: i ? i.id : null });
        if (![...S.emi_schedule.values()].some(s => s.emi_plan_id === plan.id && s.payment_status === 'pending'))
          await put('emi_plans', { ...plan, status: 'completed', updated_at: now() });
        return null;
      } finally { internal--; }
    },

    async foreclose_emi_plan(a) {
      const plan = S.emi_plans.get(a.p_plan_id);
      if (!plan || plan.status !== 'active') fail('Only active plans can be foreclosed.');
      const acc = S.accounts.get(a.p_paying_account_id);
      if (!acc) fail('Pick the paying account.');
      guardDate('transactions', { txn_date: a.p_foreclosure_date });
      const pending = [...S.emi_schedule.values()].filter(s => s.emi_plan_id === plan.id && s.payment_status === 'pending');
      const principal = r2(pending.reduce((s, r) => s + num(r.principal_component), 0));
      const fee = r2(principal * 0.03), gst = r2(fee * 0.18);
      internal++;
      try {
        if (principal > 0) await insertRow('transactions', { account_id: acc.id, type: 'emi_principal', category: 'EMI Principal', amount: principal,
          txn_date: a.p_foreclosure_date, note: `EMI foreclosure principal — ${plan.description}` });
        if (fee + gst > 0) await insertRow('transactions', { account_id: acc.id, type: 'expense', category: 'EMI Foreclosure Fee', amount: r2(fee + gst),
          txn_date: a.p_foreclosure_date, note: `EMI foreclosure fee + GST — ${plan.description}` });
        for (const s of pending) await put('emi_schedule', { ...s, payment_status: 'foreclosed' });
        await put('emi_plans', { ...plan, status: 'foreclosed', updated_at: now() });
        return { outstanding_principal: principal, foreclosure_fee: fee, gst_on_fee: gst, total_foreclosure: r2(principal + fee + gst) };
      } finally { internal--; }
    }
  };

  async function rpc(fn, args) {
    try {
      await ready;
      if (STATUS !== 'ready') fail('FCC storage is not available in this view.');
      if (!RPC[fn]) fail(`Function ${fn} is not available.`);
      const data = await RPC[fn](args || {});
      return { data, error: null };
    } catch (e) {
      if (!(e instanceof FccError)) console.error(e);
      return { data: null, error: { message: e.message || String(e) } };
    }
  }

  // ------------------------------------------------------------ import from the Supabase backup
  async function importBackup(backup, onProgress) {
    await ready;
    if (STATUS !== 'ready') fail('FCC storage is not available in this view.');
    const tables = backup && (backup.tables || backup);
    if (!tables || !Array.isArray(tables.accounts)) fail('This is not an FCC backup file (no accounts table).');
    const existing = TABLES.filter(t => t !== 'profiles').reduce((n, t) => n + S[t].size, 0);
    if (existing > 0) fail('This FCC already has data. Import works only into an empty FCC.');
    const step = (m) => onProgress && onProgress(m);
    internal++;
    try {
      const counts = {};
      for (const t of TABLES) {
        let rows = (tables[t] || []).map(r => ({ ...r }));
        if (t === 'transactions') rows = rows.filter(r => !LOAN_TYPES.includes(r.type)); // rebuilt from loan_entries
        if (t === 'accounts') rows = rows.map(r => { const o = { ...r, base: num(r.balance) }; delete o.balance; return o; });
        if (t === 'loans') rows = rows.map(r => { const o = { ...r }; delete o.balance; return o; });
        if (t === 'loan_entries') rows = rows.map(r => { const o = { ...r }; delete o.transaction_id; return o; });
        if (t === 'profiles') rows = rows.map(r => ({ ...r, id: UID }));
        for (const r of rows) S[t].set(r.id, r);
        counts[t] = rows.length;
      }
      // base = imported balance − derived effects, so every balance matches the backup to the rupee
      const target = new Map((tables.accounts || []).map(a => [a.id, num(a.balance)]));
      const d = derive();
      d.accounts.forEach(a => { const st = S.accounts.get(a.id); st.base = r2(target.get(a.id) - a._eff); });
      // check D&C balances against the backup
      const mism = [];
      derive().loans.forEach(l => {
        const src = (tables.loans || []).find(x => x.id === l.id);
        if (src && (Math.abs(num(src.balance) - l.balance) > 0.009 || (num(src.balance) !== 0 && src.type !== l.type))) mism.push(`${l.counterparty}: backup ${src.balance} ${src.type}, derived ${l.balance} ${l.type}`);
      });
      let n = 0;
      const total = TABLES.reduce((s, t) => s + S[t].size, 0);
      for (const t of TABLES) for (const r of S[t].values()) {
        await coll(t).doc(r.id).set(clone(r));
        if (++n % 25 === 0) step(`Saving ${n} / ${total}…`);
      }
      step(`Saved ${n} records.`);
      return { counts, mismatches: mism };
    } finally { internal--; }
  }

  // ------------------------------------------------------------ boot
  let readyResolve;
  const ready = new Promise(r => { readyResolve = r; });
  (async () => {
    try {
      if (!window.claude || !window.claude.use) { STATUS = 'offline'; return; }
      const timer = new Promise(r => setTimeout(() => r(null), 20000));
      DB = await Promise.race([window.claude.use('db'), timer]);
      if (!DB) { STATUS = 'offline'; return; }
      try { const u = await window.claude.use('user'); if (u && u.id) UID = (await u.id()) || UID; } catch (e) { /* keep default */ }
      const snaps = await Promise.all(TABLES.map(t => coll(t).get()));
      snaps.forEach((snap, i) => (snap.docs || []).forEach(doc => { const r = doc.data(); S[TABLES[i]].set(r.id || doc.id, { ...r }); }));
      if (!profile()) await put('profiles', { id: UID, full_name: null, timezone: 'Asia/Kolkata', books_start: null, created_at: now(), updated_at: now() });
      derive();
      STATUS = 'ready';
    } catch (e) {
      console.error(e); STATUS = 'offline';
    } finally { readyResolve(); }
  })();

  const user = () => ({ id: UID, email: EMAIL });
  const client = {
    from, rpc,
    auth: {
      getUser: async () => { await ready; return { data: { user: user() }, error: null }; },
      getSession: async () => { await ready; return { data: { session: STATUS === 'ready' ? { user: user() } : null }, error: null }; },
      signInWithPassword: async () => { await ready; return STATUS === 'ready' ? { data: { user: user(), session: { user: user() } }, error: null } : { data: null, error: { message: 'Open FCC inside Claude to sign in.' } }; },
      signOut: async () => ({ error: null }),
      updateUser: async () => ({ error: { message: 'This FCC uses your Claude login, so there is no separate password.' } }),
      onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } })
    }
  };
  window.supabase = { createClient: () => client };
  window.FCC_STORE = { ready, status: () => STATUS, importBackup, counts: () => Object.fromEntries(TABLES.map(t => [t, S[t].size])), derive };
})();
