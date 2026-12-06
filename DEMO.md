# DEMO.md — PayeeCheck live demo script (Demo Day, 15 Dec 2026, 13:00 WIB)

**Format:** live video call, 3–5 minutes, top 5 only. Presenter: human (1 person).
**Setup before the call:** MetaMask on Aevum testnet (44005) with tQDAY + tUSD8
from the faucet; UI open at the deployed URL; explorer tab open on the checkout
contract; a second wallet (or second browser profile) holding the merchant name
`kopi-senja`. All tx hashes below are collected live — keep the explorer tab
visible so judges see state change, not just slides.

Target: **4 minutes**. Rehearse twice. If anything fails live, say so and show
the passing Foundry test (`forge test --match-test test_demoFlow`) — the same
flow, deterministic.

## Storyboard (one sentence each)

> "You copy a merchant name from a chat, you paste it, you pay — and the money
> goes to a stranger. PayeeCheck checks WHO you pay before money moves."

## Minute-by-minute

### 0:00–0:45 — The attack (typo blocked)
1. Show the check card. Type `kopi_senja` (underscore) and click **Check name**.
2. UI: **NOT FOUND** + "Did you mean: kopi-senja?" — the attacker registered
   nothing; the underscore variant can't even exist (skeleton guard).
3. Click **Pay** anyway with the mistyped name → transaction **reverts**
   (`UnknownPayee`). Point at the error: "no payment to a stranger, ever."
4. (Optional, 10s) Show the registry rejecting `kopi-senjx` at registration
   time — one letter off is refused on-chain.

### 0:45–1:45 — The good path (verified payee, gasless)
1. Type the correct name `kopi-senja` → card shows **VERIFIED** + the real
   address. "This is the merchant we checked."
2. Amount 5 tUSD8, payment ID `demo-1`. Click **Pay gasless (sign + relay)**.
3. Sign the EIP-3009 message in MetaMask (no gas, no approve tx). The relayer
   submits it; receipt appears with the tx hash.
4. Open the tx in the explorer: `PaymentSettled` event, 5 tUSD8 to the merchant.
   "The payer never held tQDAY."

### 1:45–3:00 — First payment to a new payee (escrow)
1. Register a second merchant live (`toko-baru`, signed by its own wallet).
2. Pay 12 tUSD8 to `toko-baru` (standard path: approve + pay).
3. Show the merchant balance: **0 received**. Open section 4 — the payment is
   **HELD in escrow** with amount + timestamp.
4. "This is the bank-style first-transfer hold — but on-chain and transparent."
5. Click **Release** → merchant balance becomes 12 tUSD8. Show the
   `EscrowReleased` event in the explorer.
6. Pay `toko-baru` again (8 tUSD8) → settles **instantly** now: "once you know
   a payee, the hold never comes back."

### 3:00–3:45 — The safety rails (fast tour)
1. Try paying 150 tUSD8 → reverts: per-tx cap is 100 tUSD8.
2. Point at the caps + allowlist in the contract (README table) and the threat
   model: typosquat, address poisoning, first-payment fraud, relayer abuse.
3. Close: "One registry any Aevum app can reuse — CoP for invoices, payroll,
   crowdfunding. MIT licensed, `forge test` green, all on Aevum testnet."

### 3:45–4:00 — Buffer / questions
- Leave the UI + explorer on screen. Offer to re-run any step.

## Fallback plan (if live testnet is slow)

- Pre-record the same 4 minutes as a screen capture (same steps, same
  addresses) and play it while narrating; keep the `forge test` terminal ready
  to run the deterministic version of the flow.
- Never fake a tx: if a step fails, narrate the failure and show the test.

## Checklist (night before)

- [ ] Faucet topped up: payer wallet ≥ 50 tUSD8 + 0.1 tQDAY; relayer wallet funded
- [ ] `kopi-senja` registered + marked VERIFIED on the deployed registry
- [ ] UI deployed and opening without login; contract addresses in `web/config.js`
- [ ] Relayer running (`server/relay.js`) and `relayerUrl` set
- [ ] Explorer tabs pre-opened: registry, checkout, tUSD8
- [ ] Rehearsed once end-to-end, timed
