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

> Status 7 Dec 2026: contracts are built and fully tested locally (see below).
> Testnet deployment is **pending a testnet wallet + faucet claim** (see the
> event STATUS.md in the build workspace). Fill the addresses here once deployed.

| Contract | Address | Explorer |
|---|---|---|
| PayeeRegistry | _TBD_ | _TBD_ |
| PayeeGuardCheckout | _TBD_ | _TBD_ |
| tUSD8 (official) | `0x456569838f1d43009A91ebA4263147Afd7233483` | [explorer](https://explorer-test.qday.info/address/0x456569838f1d43009A91ebA4263147Afd7233483) |

Deployed from commit: _TBD_ (exact commit link added on deploy).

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
hashes are recorded here instead.

## Demo

See [DEMO.md](DEMO.md) — 4-minute live script (typo blocked → verified payee
paid gasless → first payment escrowed → released), plus the fallback video plan.
Judging-criteria mapping: [JUDGING.md](JUDGING.md).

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
