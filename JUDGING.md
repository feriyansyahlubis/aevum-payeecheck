# JUDGING.md — how PayeeCheck maps to the Aevum Builder Challenge #1 criteria

Total 100 points (qday.io). Evidence links are filled in as deployment lands.

## 1. Innovation & originality — 20 pts

- **The gap:** the starter-kit docs name "Confirmation of Payee" as a track and
  note QDay's ERC-8004 registry is internal-only for this challenge. A survey
  of 169 public challenge repos (2 Dec 2026) found 74 invoice, 44 escrow,
  ~40 spend-cap/session-key and 6 x402 entries — **zero** Confirmation-of-Payee
  entries. PayeeCheck is the CoP entry.
- **What's new here:** identity checked *before* money moves — a name registry
  with on-chain typosquat guards (skeleton collision + Levenshtein ≤ 1) plus a
  first-payment escrow. Nobody else combines CoP + escrow + gasless in one flow.
- Evidence: `src/PayeeRegistry.sol` (guards), `src/PayeeGuardCheckout.sol`
  (escrow), `test/EndToEnd.t.sol` (the typo attack failing is a test).

## 2. User experience & presentation — 15 pts

- One page, four steps: check → register → pay → escrow. The check card shows
  VERIFIED / REGISTERED / NOT FOUND + "did you mean …?" before any signature.
- No build step: `web/` is static HTML + ethers v6, served anywhere.
- Evidence: `web/index.html`, `web/app.js`, `web/config.js`.

## 3. Technical quality & platform integration — 15 pts

- Real tUSD8 on Aevum testnet 44005 (EIP-3009 gasless path, nonce bound to
  `paymentId`); Shanghai-safe bytecode (`evm_version = "shanghai"`);
  legacy txs; chunked `eth_getLogs` (1,000-block cap); HTTPS polling, no WS.
- 30 Foundry tests (27 local unit + end-to-end, 3 fork tests against the real
  tUSD8 on Aevum), incl. the full demo flow as a passing test.
- Evidence: `forge test` output, `test/*.t.sol`, deployed addresses + tx hashes
  in README (explorer verification is broken upstream — addresses + exact
  commit + tx hashes are the documented workaround).

## 4. Real-world utility — 15 pts

- Address poisoning / clipboard hijack / look-alike merchants are real,
  documented stablecoin attack classes. Paying by verified name removes the
  pasted-address step entirely. First-payment escrow mirrors how banks hold a
  first transfer to a new payee.
- Evidence: README "The problem", `DEMO.md` scenario 1 (the attack, blocked).

## 5. Safety, trust & controls — 15 pts

- Safety is the product, not a feature: unknown names revert; typosquat names
  can't register; first payments escrow; per-tx + daily caps; allowlist with
  instant revocation; paymentId replay protection; `NonReentrant`; relayer
  rails (single function, signature-bound amounts, rate limit + daily cap).
- Evidence: `src/PayeeGuardCheckout.sol`, README "Threat model",
  `server/relay.js`.

## 6. Demo — 10 pts

- 4-minute live script in `DEMO.md`: typo blocked → verified payee paid
  gasless → first payment escrowed → released, all visible in the explorer.
- The same flow exists as a passing test (`test/EndToEnd.t.sol::test_demoFlow`).

## 7. Documentation — 10 pts

- README (problem, architecture, run instructions, threat model, credits),
  this file, `DEMO.md`, inline NatSpec on every contract, and a deploy log
  (addresses + commit + tx hashes) in the README.

## 8. Ecosystem contribution / reusable open source (DoraHacks, no explicit weight)

- MIT licensed. `PayeeRegistry` is a drop-in name→address primitive any other
  Aevum builder can reuse (CoP for invoices, payroll, crowdfunding). The
  relayer is a minimal, documented starting point for gasless apps.
