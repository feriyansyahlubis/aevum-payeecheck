# DEPLOY-RUNBOOK.md — P0: deploy + verify + host + demo transactions

> For the HUMAN (user / parent agent). Agents must NOT do this alone: it
> needs a testnet wallet, a faucet claim, and (for hosting) a few clicks.
> Nothing here spends real money — Aevum testnet only (tQDAY / tUSD8 have no
> value). Never use a mainnet key for any step below.

## 0. What "done" looks like

- [ ] `PayeeRegistry` + `PayeeGuardCheckout` deployed on Aevum testnet 44005
- [ ] Source verification attempted on the explorer; outcome recorded
      (success or failure + reason)
- [ ] Addresses + deploy tx hashes + block numbers in `README.md`,
      `JUDGING.md`, `JUDGE.md`, `web/config.js`
- [ ] UI hosted live (public URL)
- [ ] Demo transactions on-chain with tx hashes (typo revert, gasless pay,
      escrow → release) + live attack run recorded in `ATTACK-TEST.md`
- [ ] `forge snapshot` numbers filled into `GAS.md`

## 1. Testnet wallet (human, ~10 min)

1. Create a FRESH EVM wallet for testing only (MetaMask → new account, or
   `cast wallet new`). Label it "Aevum testnet only".
2. NEVER import a mainnet key or the Bitget wallet. This wallet holds only
   testnet tokens.

## 2. Faucet (human — pick ONE path that works)

**Path A — web faucet** (`faucet.qday.info`, 5 tQDAY / 24h per address):
the receiving address must hold ~0.0001 ETH / 1 USDT / 1 USDC on **Ethereum
mainnet** — a fresh testnet-only wallet CANNOT claim. If the user has a
mainnet address with a small balance, send that address's tQDAY claim to the
testnet wallet (or claim to an address that already qualifies).

**Path B — Discord QDay `/faucet`** (1 tQDAY + 5 tUSD8, once per Discord
account + once per address): needs a Discord account that is NOT brand-new
+ the Verified role. Run `/faucet <testnet-address>` in the QDay Discord.

**What you need for deploy + demo:** at least ~0.05 tQDAY for gas (deploy
is 2 contracts + a few txs at ~1 gwei — cheap) and ~50 tUSD8 for the demo
payments (5 tUSD8 from Discord + more via a second claim / from the team).
Confirm and record: deployer address, tQDAY balance, tUSD8 balance.

## 3. Deploy (human runs; agent may type the commands)

```bash
cd aevum-payeecheck
cast wallet import aevum-deployer --interactive   # keystore, never a raw key in a file
forge script script/Deploy.s.sol --rpc-url https://rpc-test.qday.info \
  --account aevum-deployer --legacy --broadcast
```

- `--legacy`: Aevum testnet needs type-0 transactions.
- Default caps: 100 tUSD8/tx, 500 tUSD8/day (`MAX_PER_TX` / `DAILY_CAP` env
  override, whole tUSD8 units).
- Record from the output: chain id, token, registry address, checkout
  address, deploy tx hashes, block numbers.

## 4. Source verification (attempt — outcome unknown)

The starter-kit docs say the explorer CANNOT verify contracts. Parapet
(another entrant) reports Blockscout verification DOES work. Try it and
record what actually happens:

```bash
forge verify-contract <REGISTRY_ADDRESS> src/PayeeRegistry.sol:PayeeRegistry \
  --chain 44005 --verifier blockscout \
  --verifier-url https://explorer-test.qday.info/api/
forge verify-contract <CHECKOUT_ADDRESS> src/PayeeGuardCheckout.sol:PayeeGuardCheckout \
  --chain 44005 --verifier blockscout \
  --verifier-url https://explorer-test.qday.info/api/
```

- If the verifier URL above is wrong, check the explorer's "Verify contract"
  page for the correct API endpoint and note it here.
- If verification fails: record the exact error in the README (like the
  starter kit does) — addresses + exact commit + tx hashes remain the
  documented workaround. Do NOT claim "verified" unless the explorer shows it.

## 5. Wire the addresses in

- `web/config.js`: set `registryAddress` + `checkoutAddress` (remove the
  `0x0000…` placeholders).
- `README.md`: fill the contract table + "Deployed from commit: <exact
  commit link>" + a "Demo transactions" section (step 7).
- `JUDGING.md` §3 + `JUDGE.md` Check 4: fill the addresses.
- Commit + push (see `README-PATCH.md` — the P1 files move in first).

## 6. Host the UI (human clicks, ~15 min)

Option A — **Netlify Drop**: drag the `web/` folder onto
https://app.netlify.com/drop → public URL. Point it at the deployed
addresses (step 5 already done in `config.js`).

Option B — **Vercel**: `vercel` in the repo with `web/` as the output
directory (static, no build step).

Option C — **GitHub Pages**: Pages serves from a branch root or `/docs`,
not from `web/` directly — use a `gh-pages` branch containing the contents
of `web/` at its root.

Record the live URL in `README.md` (top), `JUDGE.md` Check 5, `DEMO.md`.

## 7. Demo transactions (human runs with the deployer wallet, ~30 min)

Run the `DEMO.md` script for real and collect every tx hash:

1. Register `kopi-senja` (EIP-712, merchant key) → tx hash.
2. Attacker tries to register `kopi_senja` → REVERTS (record the failed tx
   hash / error — a revert is the evidence).
3. Payer mistypes and pays `kopi_senja` → REVERTS (`UnknownPayee`).
4. First payment 12 tUSD8 to `kopi-senja` → escrowed (tx hash).
5. Payer releases the escrow → payee receives 12 tUSD8 (tx hash).
6. Second payment 8 tUSD8 → settles instantly (tx hash).
7. Gasless payment 5 tUSD8 (payer signs EIP-3009, relayer submits) → tx hash.
8. Optional: refund flow on a fresh escrow (tx hash).

Write every hash + explorer link into `README.md` ("Demo transactions")
and `JUDGE.md` Check 4.

## 8. Live attack run (after step 7, ~1 h)

Re-run the five headline attacks against the DEPLOYED contracts with `cast`
and record tx hashes in `ATTACK-TEST.md`:

| Live case | Command sketch |
|---|---|
| Register typosquat `acme-p4y` → revert | `cast send <REGISTRY> "register(string,address,bytes)" …` (needs a valid EIP-712 sig for the attacker) |
| Pay typo name → revert | `cast send <CHECKOUT> "payByName(string,uint256,bytes32)" "kopi_senja" 12000000 <id>` |
| Gasless pay, substituted name → revert | submit the signed authorisation with the wrong name via the relayer |
| Escrow release before 24h by payee → revert | `cast send <CHECKOUT> "releaseEscrowAfterHold(bytes32)" <id>` |
| Replay `paymentId` → revert | re-submit step 4's payment with the same id |

## 9. Relayer (optional, after hosting)

```bash
cd server && npm install
CHECKOUT_ADDRESS=0x... RELAYER_PRIVATE_KEY=<testnet-only key> npm start
```

Set `relayerUrl` in `web/config.js` to the relayer's public URL so the UI's
gasless mode works live. The relayer key must be a TESTNET-ONLY key.
