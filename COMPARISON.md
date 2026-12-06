# COMPARISON.md — PayeeCheck vs the other Confirmation-of-Payee entries

> Honest comparison, 7 Des 2026. Sources: the entrants' public repos/docs as
> surveyed in `leaderboard-top3.md` / `top3-dissection.md` (build workspace).
> If any entry has improved since, this file is stale — check their repos.

## The correction first

An earlier version of our docs claimed PayeeCheck was "the only CoP entry".
**That is no longer true and we correct it here:**

- **Parapet** (since 18 Nov 2026) built Confirmation-of-Payee for agent
  vaults — skeleton/normalised names + allowlist + 187-attack corpus.
- **Aevum Pay V4** (5 Dec 2026) added CoP: unique-per-skeleton names +
  timelock, shown on the pay page.

PayeeCheck is one of (at least) three CoP entries. What follows is where we
actually win and lose against them.

## Head-to-head

| | PayeeCheck (us) | Parapet (#3) | Aevum Pay V4 (#1) |
|---|---|---|---|
| CoP enforcement | **Payment-time REVERT** on Levenshtein ≤ 1 at registration + unknown-name revert at pay time | Skeleton + allowlist; enforcement via approval bands/queue (agent flow) | Skeleton + timelock; shown on pay page (passive — does not revert the payment) |
| First-payment protection | **Escrow + payer confirm, auto-release 24h, for HUMAN payers** | Approval queue for agent spend | Approval queue for agent spend |
| Pay-by-name audience | Human payer → merchant | Agent vault with an owner | Invoice payer / agent |
| Gasless | **Real EIP-3009 + relayer built** (not yet proven live — needs deploy) | Simulated only (toggle "Simulated" in the app) | Real (standard/gasless/batch modes) |
| Attack evidence | 25 adversarial Foundry cases (this repo) + 4 audit PoCs; live run TBD after deploy | **187 attacks on-chain + 245/245 tx re-verification — the gold standard** | 17/17 + 16/16 live attacks + 94 adversarial + fuzz/invariant |
| Deployed + source-verified | **NO — not yet (wallet/faucet blocker)** | YES (25–29 Nov) | YES |
| Live demo | UI built, not hosted; no video yet | 3 videos + proof page (live-mode not yet on real chain) | Docs + Netting page + receipts |
| Test count | 56 local + 3 fork (after this round) | 320 tests + engine + SDK + Docker + CI | 255 tests + fuzz 10k + invariant 128k calls |
| Scope | One flow, done deeply (CoP + guarded pay) | Agent vault (wider than us) | **Whole product family** (invoice → netting → subscription → SDK/MCP) |
| Ecosystem | Repo only (MIT) | SDK + engine + Docker | **SDK + MCP + relayer + llms.txt** |

## Where we WIN (real differentiators)

1. **Typosquat guard ENFORCED at payment time (Levenshtein ≤ 1 on-chain).**
   Neither Parapet nor Aevum Pay reverts a payment because the name is
   one edit away. Ours does — proven by tests R1/R2 and the demo flow.
2. **First-payment escrow for human payers.** Both rivals hold/approve
   AGENT spend; nobody else escrows a human's first payment to a new payee
   with payer confirm + 24h auto-release.
3. **Pay-by-name for ordinary people, not agents.** The widest real-world
   market of the three — and the easiest story for a non-technical judge.
4. **Gasless is built, not simulated.** Parapet's gasless is a simulation;
   our relayer (`server/relay.js`) + EIP-3009 path already exists and is
   tested against the real tUSD8 domain separator in fork tests.

## Where we LOSE (honest)

1. **Not deployed.** Both rivals are live + source-verified with tx hashes.
   Until P0 lands, this gap outweighs everything above.
2. **Attack evidence is smaller.** 25 cases vs Parapet's 187 on-chain. Ours
   is the right shape (same categories) but a fraction of the depth, and
   none of it is live yet.
3. **Narrow scope, no ecosystem.** No SDK, no MCP, no CI, no netting,
   no invoices. Aevum Pay answers every judging criterion with a feature;
   we answer with one flow done well.
4. **No traction.** 0 stars/forks/users, same as Parapet; Aevum Pay and ACH
   have real usage numbers we cannot match in 4 days.

## Related non-CoP entries (context)

- **Aevum Clearing House (#2):** netting is a different track — the most
  original idea in the competition (0/169 repos). We do not compete with it
  on originality; we compete with Parapet head-to-head on CoP.
- **RelayPay / AevumGuard:** bulk-pay and vault entries, both deployed with
  demos. They set the bar for "deployed + demo" that we must clear in P0.

## Verdict for the judges

If you judge CoP alone: Parapet has the deepest proof, we have the strongest
payment-time enforcement and the only human first-payment escrow. The
deciding factor is P0 — a deployed PayeeCheck with a live demo, real gasless
payments and a live attack run beats a mock-mode rival; without deploy, we
lose to both rivals on evidence.
