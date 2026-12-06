# JUDGE.md — verify PayeeCheck in 5 minutes

> For the judges of Aevum Builder Challenge #1. No wallet, no funds, no
> install beyond Foundry needed for checks 1–3. Checks 4–5 need the testnet
> (read-only — no wallet needed to look).

## Check 1 (30s) — the repo is real and the code is original

- Repo: https://github.com/feriyansyahlubis/aevum-payeecheck (public, MIT)
- Read `README.md` (problem → architecture → how to run), then
  `src/PayeeRegistry.sol` (~250 lines) and `src/PayeeGuardCheckout.sol`
  (~230 lines). All PayeeCheck contracts, tests, UI and relayer code is
  original work for this entry; the EIP-3009 gasless pattern and Aevum
  network quirks follow the official `qday-io/aevum-starter-kit` (MIT,
  credited in the README).

## Check 2 (2 min) — build + full test suite, zero failures

```bash
git clone https://github.com/feriyansyahlubis/aevum-payeecheck.git
cd aevum-payeecheck
forge build   # 0 errors (Shanghai EVM, OpenZeppelin 5.0.2)
forge test    # 56 local tests: 31 existing + 25 adversarial, 0 failed
```

Fork tests against the REAL tUSD8 on Aevum (read-only, no wallet):

```bash
forge test --fork-url https://rpc-test.qday.info --fork-block-number <recent>
# + 3 fork tests: register → pay → escrow → release, and gasless EIP-3009
#   with the real tUSD8 domain separator
```

## Check 3 (1 min) — the security story is proven, not claimed

- `SECURITY.md` — threat model + internal audit 7 Des 2026 (1 High, 1 Medium,
  2 Low — all fixed) + 8 honest known limitations.
- `ATTACK-TEST.md` — 25 adversarial cases (`test/Adversarial.t.sol`,
  R1–R10 + C1–C15): typosquat registration, homoglyph digit-swap, cross-
  contract signature replay, forged/expired/tampered gasless authorisations,
  double release/refund, reentrancy via a malicious token. Every case asserts
  the attack FAILS and the legitimate flow still works.
- `test/AuditPoC.t.sol` — the 4 audit findings as red→green proof tests.

## Check 4 (1 min) — the contracts are live on Aevum testnet

> Status 7 Des 2026: NOT YET DEPLOYED — wallet + faucet pending (human
> blocker). Fill this section in on deploy; do not judge this check until then.

| Contract | Address | Explorer |
|---|---|---|
| PayeeRegistry | _TBD_ | _TBD_ |
| PayeeGuardCheckout | _TBD_ | _TBD_ |
| tUSD8 (official) | `0x456569838f1d43009A91ebA4263147Afd7233483` | [explorer](https://explorer-test.qday.info/address/0x456569838f1d43009A91ebA4263147Afd7233483) |

- Source verification: attempted via Blockscout on deploy (see README for
  the outcome — the starter-kit docs say verification is broken, another
  entrant reports it works; we record what actually happened).
- Demo transactions (tx hashes + explorer links): see README "Demo
  transactions" — typo payment reverted, gasless payment succeeded,
  first payment escrowed then released.

## Check 5 (30s) — the demo

- Live UI: _TBD (hosted after deploy)_ — or run locally: `cd web &&
  python3 -m http.server 8000`, open http://localhost:8000, connect MetaMask
  on chain 44005.
- Script: `DEMO.md` (4 minutes) — typo blocked → verified payee paid
  gasless → first payment escrowed → released. The same flow is a passing
  test: `test/EndToEnd.t.sol::test_demoFlow`.
- How this maps to the 100 judging points: `JUDGING.md`.
- Honest comparison with the other Confirmation-of-Payee entries:
  `COMPARISON.md` (where we win, where we lose).
