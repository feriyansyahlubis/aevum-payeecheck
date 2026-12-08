# PayeeCheck — Confirmation of Payee + gasless stablecoin payments on Aevum

**Aevum Builder Challenge #1 (QDay × DoraHacks) — track: Confirmation of Payee.**

Before you pay, check *who* you're paying — not just how much. PayeeCheck is a
name→address registry with typosquat protection plus a guarded tUSD8 checkout:
unknown names can't be paid, look-alike names can't be registered, the first
payment to a new payee is held in escrow until the payer confirms it, and every
payment respects a per-transaction cap and a daily cap. Payments can also be
gasless via EIP-3009 + a relayer, so the payer needs no tQDAY.

- Chain: **QDay Aevum Testnet, chain ID 44005** — RPC `https://rpc-test.qday.info`
- Token: **tUSD8** `0x456569838f1d43009A91ebA4263147Afd7233483` (6 decimals, EIP-2612 + EIP-3009)
- Explorer: https://explorer-test.qday.info
- Prize wallet (USDT payout, if we win): `0x04F766eD69F7C0d32839755Ca9cd83665b7ba9cA`

## The problem

Stablecoin payments fail silently in one specific way: you paste the wrong
address. Address poisoning, clipboard hijackers and look-alike merchant names
("acme-pay" vs "acme_pay") all exploit the fact that a raw hex address carries
no identity. Existing Aevum entries cluster on invoices, escrow and netting. The
starter-kit docs call out a Confirmation-of-Payee layer (QDay's ERC-8004
registry is still internal testing and not open for this challenge, so the
mapping lives in our own contract) — and we are not the only entry that
built it: Parapet (since 18 Nov 2026) built CoP for agent vaults, and
Aevum Pay V4 (5 Dec 2026) added CoP to its invoice flow. What is different
here: our typosquat guard is ENFORCED at payment time (Levenshtein ≤ 1
reverts the registration, unknown names revert the payment), and our
first-payment escrow protects HUMAN payers — see COMPARISON.md for the
honest head-to-head.

## How it works

```
1. Merchant registers a name     PayeeRegistry.register("kopi-senja", owner, sig)
   - EIP-712 signature must come from the claimed address itself
   - skeleton check blocks "kopi_senja" (separator-only difference)
   - edit-distance check blocks "kopi-senjx" (1 letter off)
   - admin can mark a payee VERIFIED after an off-chain check

2. Payer checks the name         registry.resolve("kopi-senja") -> (address, verified, exists)
                                  registry.suggest("kopi_senja") -> ["kopi-senja"] on a typo

3. Payer pays by name            checkout.payByName("kopi-senja", 12e6, paymentId)
   - unknown name            -> reverts (UnknownPayee)
   - allowlisted / known     -> settles instantly to the payee
   - first payment, new payee-> held in escrow (24h hold)
   - caps: maxPerTx + dailyCap per payer, enforced on every path
   - gasless: sign EIP-3009 ReceiveWithAuthorization, relayer submits
     payByNameWithAuthorization (nonce bound to paymentId, non-replayable)

4. Escrow                        releaseEscrow (payer) / refundEscrow (payer) /
                                  releaseEscrowAfterHold (anyone, after 24h)
```

## Contracts (deployed on Aevum testnet 44005)

> Status 8 Dec 2026: **DEPLOYED** on Aevum testnet 44005 (block 5196922).
> Deployer (VM wallet): `0x6f53af1911d9582354324489775bdBae0A970b27`.
> Deploy txs: registry
> [`0x99e2c7622ff52e92cf73591446568f428e2d20a547d984e6c70f66ea43caa372`](https://explorer-test.qday.info/tx/0x99e2c7622ff52e92cf73591446568f428e2d20a547d984e6c70f66ea43caa372),
> checkout
> [`0x5429b2c24effdd4b948aa4b07f22fa972abd8131094f087b2f7527a21b7d2586`](https://explorer-test.qday.info/tx/0x5429b2c24effdd4b948aa4b07f22fa972abd8131094f087b2f7527a21b7d2586).
> Both contracts source-verified on Blockscout (see below).

| Contract | Address | Explorer |
|---|---|---|
| PayeeRegistry | `0xbC8a7bEd43FA33bc41881fb569275BDDA6ed37d9` | [explorer](https://explorer-test.qday.info/address/0xbC8a7bEd43FA33bc41881fb569275BDDA6ed37d9) |
| PayeeGuardCheckout | `0x9d3483D50DaE4ff6E73Ee74E04f91aB23CB445fa` | [explorer](https://explorer-test.qday.info/address/0x9d3483D50DaE4ff6E73Ee74E04f91aB23CB445fa) |
| tUSD8 (official) | `0x456569838f1d43009A91ebA4263147Afd7233483` | [explorer](https://explorer-test.qday.info/address/0x456569838f1d43009A91ebA4263147Afd7233483) |

Deployed from commit: [`c53df33`](https://github.com/feriyansyahlubis/aevum-payeecheck/commit/c53df33) (P1: adversarial corpus + audit fixes).

Default caps at deploy: max 100 tUSD8 per tx, 500 tUSD8 per payer per day
(override with `MAX_PER_TX` / `DAILY_CAP` env, whole tUSD8 units).

## Repo layout

```
src/PayeeRegistry.sol        name -> address registry, EIP-712 claim, typosquat guards
src/PayeeGuardCheckout.sol   guarded tUSD8 payments, first-payment escrow, caps, EIP-3009 gasless
src/mocks/MockUSD8.sol       local stand-in for tUSD8 (6 decimals, EIP-3009) — tests only
script/Deploy.s.sol          deploy to Aevum testnet (real tUSD8) or local anvil (mock)
test/                        unit + end-to-end (demo flow as a test)
web/                         static single-page UI (ethers v6, no build step)
server/relay.js              minimal EIP-3009 relayer (rate limit + daily cap, testnet-only)
```

## Run it locally

Prereqs: [Foundry](https://book.getfoundry.sh/getting-started/installation)
(`forge`/`cast`), Node 22+ for the relayer/UI only.

```bash
# 1. Contracts: build + test (no network needed)
forge build
forge test

# 2. Fork test against the REAL tUSD8 on Aevum (read-only, no wallet needed)
forge test --fork-url https://rpc-test.qday.info --fork-block-number <recent>

# 3. Deploy to Aevum testnet (needs a TESTNET-ONLY wallet in a cast keystore
#    funded from the faucet — never use a mainnet key)
cast wallet import aevum-deployer --interactive
forge script script/Deploy.s.sol --rpc-url https://rpc-test.qday.info \
  --account aevum-deployer --legacy --broadcast

# 4. Web UI (static files — serve the web/ folder any way you like)
cd web
# fill registryAddress + checkoutAddress in config.js first
python3 -m http.server 8000
# open http://localhost:8000 — connect MetaMask on chain 44005

# 5. Relayer (optional, enables gasless mode in the UI)
cd server && npm install
CHECKOUT_ADDRESS=0x... RELAYER_PRIVATE_KEY=<testnet-only key> npm start
# set relayerUrl in web/config.js to http://localhost:3000/relay
```

Aevum quirks handled: EVM version **Shanghai** (no Cancun opcodes),
**legacy (type 0)** transactions, HTTPS-only RPC (no WebSocket — the UI polls
and reads events with chunked `eth_getLogs`, max 1,000 blocks per call), and
the explorer can't verify contracts yet, so addresses + exact commit + tx
hashes are recorded here instead. (Correction, 8 Dec 2026: source
verification was attempted via Blockscout on deploy — **verified** for both
contracts:
[PayeeRegistry](https://explorer-test.qday.info/address/0xbC8a7bEd43FA33bc41881fb569275BDDA6ed37d9)
and
[PayeeGuardCheckout](https://explorer-test.qday.info/address/0x9d3483D50DaE4ff6E73Ee74E04f91aB23CB445fa).
The starter-kit docs say the explorer cannot verify contracts, while another
entrant (Parapet) reports Blockscout verification works; the outcome above is
what actually happened for this repo. Either way, addresses + exact commit +
tx hashes are recorded here as the primary evidence.)

## Demo

See [DEMO.md](DEMO.md) — 4-minute live script (typo blocked → verified payee
paid gasless → first payment escrowed → released), plus the fallback video plan.
Judging-criteria mapping: [JUDGING.md](JUDGING.md).

### Demo transactions (live, 8 Dec 2026 — small demo, 5 tUSD8 faucet budget)

Payer: VM wallet `0x6f53af1911d9582354324489775bdBae0A970b27`. Merchant:
fresh testnet-only wallet `0x59688706F062F6c3139a1577B5A95379Ab6E924c`
(registered name `kopi-senja`, marked VERIFIED). Full flow in
[`script/DemoSmall.s.sol`](script/DemoSmall.s.sol); revert demos via `cast send`
with `--gas-limit` (the node refuses `eth_estimateGas` on reverting calls).

| Step | Result | Tx |
|---|---|---|
| Register `kopi-senja` → merchant | ✅ success | [0x9e8082…fdd8a](https://explorer-test.qday.info/tx/0x9e808262d17ba34eb85487d3932b7d0363280d2ea9c99f80b64edba7ec7fdd8a) |
| `setVerified("kopi-senja", true)` | ✅ success | [0xa8effc…2fbb](https://explorer-test.qday.info/tx/0xa8effc52bef79b3b1e29ccd25a8dd96c16e9282988321481a0a67497a79c2fbb) |
| Squat-register `kopi_senja` | ⛔ reverts `SkeletonTaken("kopi-senja")` (status 0, block 5197208) | [0xccd0d4…9dcbe](https://explorer-test.qday.info/tx/0xccd0d4206851a5d971eab310ba35a577ec256d5c15fae177fc35cf0cfa89dcbe) |
| Typo-register `kopi-senjx` | ⛔ reverts `TooSimilar("kopi-senja")` (status 0, block 5197214) | [0x7853b1…73229](https://explorer-test.qday.info/tx/0x7853b14c4ecac33431894967cfa78de68b4017c55608921b4a0d77edf4d73229) |
| Pay mistyped name `kopi_senja` 2 tUSD8 | ⛔ reverts `UnknownPayee("kopi_senja")` (status 0, block 5197220) | [0xc60dde…b1a0](https://explorer-test.qday.info/tx/0xc60dde97024ff07aea8543acb62bb702ccc231a927d011683bf44ae39de1b1a0) |
| Approve checkout 4 tUSD8 | ✅ success | [0xf1b163…569d8f](https://explorer-test.qday.info/tx/0xf1b16335a1e7a07e2c465a800065fbe72d423b0a0588fb09d4ed00a9d1569d8f) |
| First pay 2 tUSD8 → escrowed (merchant 0, checkout holds 2) | ✅ success | [0x469749…2f97](https://explorer-test.qday.info/tx/0x4697492c331af87702b05e537b0ad38fc054079eee40bc0fdb5ed8871cfc2f97) |
| Release escrow → merchant 2 tUSD8 | ✅ success | [0x6a9560…7f036e](https://explorer-test.qday.info/tx/0x6a95603b16fea74d15a2258e40d35cce94a961f6564d75f1eacb6db77f7f036e) |
| Gasless pay 2 tUSD8 (EIP-3009, payer signs, VM wallet relays) | ✅ success, settles instantly | [0x2f21b7…f5011](https://explorer-test.qday.info/tx/0x2f21b7f1d5c0b480c74e0fc98663ee0abafa192c9f0f2e22a6514a38989f5011) |

End state: merchant **4 tUSD8**, payer **1 tUSD8** left, checkout **0**.
Note: payer and merchant are two different wallets, but both are
testnet-only wallets controlled by the team for this small demo (the full
DEMO.md flow with a separate human merchant is for Demo Day).

## Threat model (short)

- **Typosquat / look-alike names** — skeleton + edit-distance-1 guards at
  registration; `suggest()` warns the UI on a mistyped name before paying.
- **Address poisoning** — payments go by registered name only; there is no
  "pay this raw address" function, so a poisoned address in history can't be
  pasted into the flow.
- **First-payment fraud** — first payment to a new payee is escrowed; the payer
  releases or refunds. A 24h auto-release stops funds locking forever.
- **Relayer abuse** — the relayer can only call `payByNameWithAuthorization`
  on one checkout; the EIP-3009 nonce is bound to **(payer, resolved payee
  address, paymentId)**, so swapping the payee name invalidates the signature
  on-chain — the relayer cannot redirect a gasless payment (audit fix, 7 Des
  2026; the pre-fix nonce was bound only to `paymentId`). Per-IP rate limit +
  daily cap. See [SECURITY.md](SECURITY.md).
- **Runaway spend** — per-tx cap + daily cap per payer; allowlist is
  admin-controlled and revocable; `paymentId` replay is rejected on-chain
  (uniqueness is per payer). Refunding a held escrow credits the daily-cap
  budget back; a revoked name cannot be re-listed by replaying its old
  registration signature (single-use nonce per owner).
- **What this is NOT** — verification badges are admin-attested, not
  cryptographic identity; caps are per-payer, not per-device; the registry's
  distance-1 scan is O(names) and fits a payee directory, not a global ENS.
  Full audit record: [SECURITY.md](SECURITY.md).

## Credits & license

MIT. Built for the Aevum Builder Challenge #1. Patterns for the EIP-3009
gasless flow and the Aevum network quirks follow the official
[qday-io/aevum-starter-kit](https://github.com/qday-io/aevum-starter-kit)
(MIT); all PayeeCheck contracts, tests, UI and relayer code are original work
written for this entry. OpenZeppelin Contracts (MIT) via Foundry.
