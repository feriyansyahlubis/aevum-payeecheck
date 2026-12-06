# SECURITY — PayeeCheck audit record

> Status: 7 Des 2026. Contracts NOT yet deployed to Aevum testnet (wallet +
> faucet blocker — see `DEPLOY-RUNBOOK.md`). Everything below is verified
> locally with Foundry unless marked otherwise. No third-party audit has been
> performed; the audit record here is an internal review (7 Des 2026) with
> red→green proof-of-concept tests.

Internal audit, 7 Des 2026 (skill `web3-bug-hunt`: grep arsenal + 7-Question
Gate, same method as the Beanstalk audit). Read-only review of
`src/PayeeRegistry.sol` + `src/PayeeGuardCheckout.sol`, then proof-of-concept
tests in `test/AuditPoC.t.sol` written **before** the fixes: each test asserts
the secure behaviour, so it FAILS on the pre-fix code (the failure is the
proof) and PASSES after the fix (red → green, verified with
`forge test`: 4/4 failed pre-fix, 31/31 passed post-fix, plus 3/3 fork tests
against the real tUSD8 on Aevum testnet).

## Threat model

| Threat | Defence | Where |
|---|---|---|
| Typosquat / look-alike merchant name | Skeleton collision (separators/case) + Levenshtein ≤ 1 rejection at registration; `suggest()` warns the UI before paying | `PayeeRegistry.register`, `suggest` |
| Address poisoning / clipboard hijack | There is NO "pay this raw address" function — payments go by registered name only | `PayeeGuardCheckout.payByName` |
| Paying a stranger / unknown name | Unknown name reverts (`UnknownPayee`) | `payByName`, `payByNameWithAuthorization` |
| First-payment fraud | First payment to a new payee is held in escrow 24h; payer releases or refunds; auto-release after the hold so funds can't lock forever | `Escrow`, `releaseEscrow`, `refundEscrow`, `releaseEscrowAfterHold` |
| Malicious relayer redirecting a gasless payment | EIP-3009 nonce is bound to (checkout, payer, RESOLVED payee address, paymentId) — substituting the name changes the nonce and the token rejects the signature (audit fix, 7 Des 2026) | `authorizationNonce`, `payByNameWithAuthorization` |
| Replay of a payment | `paymentId` unique per payer, shared across the standard and gasless paths | `_checkPayment`, `paymentUsed` |
| Replay of a registration signature | Per-owner nonce in the EIP-712 struct; a revoked name cannot be re-listed with its old public signature (audit fix, 7 Des 2026) | `PayeeRegistry.register`, `nonces` |
| Runaway spend / compromised payer key | Per-tx cap + daily cap per payer on every path (incl. gasless); refund restores the daily-cap budget | `_checkPayment`, `refundEscrow` |
| Reentrancy via a malicious token | `NonReentrant` on all state-changing payment functions | `PayeeGuardCheckout` |
| Rogue allowlist / caps changes | Admin functions are `onlyOwner`; zero-address guarded | `setAllowlisted`, `setCaps` |

## Fixed

### A — Gasless payee substitution (High, theft up to maxPerTx per payment)
`PayeeGuardCheckout.payByNameWithAuthorization`: the EIP-3009 signature
covered `(from, to=checkout, value, validAfter, validBefore, nonce)` with
`nonce = keccak256(checkout, paymentId)` — the payee **name was not in the
signature at all**. A malicious relayer (or a mempool front-runner) could
submit the payer's exact signature with a different registered name: funds
went to escrow `(payer, attacker)`, and after 24h anyone — including the
attacker — could call `releaseEscrowAfterHold` and take them. The old
`server/relay.js` comment and README threat model both wrongly claimed the
relayer "cannot alter the payment".
**Fix:** `authorizationNonce(from, payee, paymentId)` now binds the resolved
payee address; the UI resolves the name before signing. Substituting a name
changes the nonce and the token rejects the signature. The EIP-3009 signature
itself already binds amount + recipient contract + validity window.

### B — `paymentId` uniqueness was global, not per payer (Low, griefing)
`paymentUsed` was `mapping(bytes32 => bool)` although the docstring promised
"unique per payer": any payer could squat another payer's id with a 1-unit
payment to themselves and make the victim's transaction revert.
**Fix:** `mapping(address payer => mapping(bytes32 => bool))`.

### C — Refund did not restore the daily-cap budget (Low, accounting desync)
`spentToday` was incremented at payment time and never decremented on
`refundEscrow`: pay 5×100 (cap 500), refund everything, still locked out for
the rest of the day despite a full balance. Fail-safe direction (over-counts)
but demonstrably wrong accounting.
**Fix:** `Escrow` stores the UTC `day` of the payment; `refundEscrow`
decrements that day's bucket. (Release does not decrement — released funds
stay spent.)

### D — Revoked name re-listable by signature replay (Medium, takedown bypass)
`RegisterName` had no nonce: after a name was revoked (by its owner or by the
admin), anyone could replay the original, publicly visible registration
signature and re-list the name to the same owner — admin takedown was not
durable.
**Fix:** the signed struct is now `RegisterName(string name, address owner,
uint256 nonce)` with a per-owner `nonces` counter consumed on registration.
Only a fresh signature from the owner can register again.

## Checked and clean (grep arsenal + manual review)

- **Reentrancy:** all state-changing payment/escrow functions `nonReentrant`;
  checks-effects-interactions throughout (status / `paymentUsed` / `spentToday`
  written before any external token call).
- **Access control:** every sibling checked — `setVerified`, `setAllowlisted`,
  `setCaps` are `onlyOwner`; `revoke` is name-owner-or-admin; `releaseEscrow` /
  `refundEscrow` check `msg.sender == e.payer`. No missing modifier, no
  `tx.origin`, no silent `if`-only modifier.
- **Signatures:** EIP-712 domain includes `chainId` + verifying contract
  (OpenZeppelin `EIP712`) — no cross-chain replay; `ECDSA.tryRecover` returns
  `address(0)` on invalid/malleable signatures, which never equals a real
  owner. EIP-3009 nonces are per-authorizer on the token.
- **Token handling:** `SafeERC20` everywhere; tUSD8 is a standard USDC-style
  token (6 decimals, no transfer fee — verified against the real token in the
  fork test), so no fee-on-transfer accounting gap. No `delegatecall`,
  `selfdestruct`, `upgradeTo`, or proxy — contracts are immutable after deploy.
- **Oracle / price:** none — the contract never prices anything; the app must
  check `amount` against the invoice before calling (documented in the
  contract NatSpec).
- **MockUSD8 public `mint`:** test-only mock, never deployed on testnet
  (`script/Deploy.s.sol` uses the real tUSD8 at
  `0x456569838f1d43009A91ebA4263147Afd7233483`).

## Known, accepted limitations (not bugs)

- **Admin trust:** the contract owner can revoke any name, allowlist any
  address, and change caps (including to 0, which pauses payments). By design
  for a hackathon demo; documented, not a fund-theft path — the owner can
  never move user funds.
- **Registry scan is O(names):** the Levenshtein distance-1 guard scans all
  registered names per registration. Documented; fits a payee directory, not
  a global ENS. An attacker bloating the registry pays gas per name.
- **Escrow trust window:** the payer can refund any time before release, and
  the payee can trigger auto-release after 24h. That is the documented deal:
  first payments are payer-confirmed, not payee-guaranteed.
- **No expiry on registration signatures beyond the nonce:** a signed
  registration stays valid until used. The nonce bounds it to one use.
- **tUSD8 itself** (deployed by QDay) is out of scope and trusted as a
  standard EIP-3009/2612 token.

## How to re-verify

```bash
forge build            # 0 errors
forge test             # 56 passed, 0 failed, 1 skipped (57 total; 25 adversarial incl.)
forge test --match-contract AevumForkTest --fork-url https://rpc-test.qday.info
                       # 3 passed against the real tUSD8 (read-only fork)
node --check web/app.js && node --check server/relay.js
```

## Adversarial corpus

25 attack cases in `test/Adversarial.t.sol` (registry R1–R10, checkout
C1–C15), run as `forge test --match-contract AdversarialTest`. Every case
asserts the attack fails AND the legitimate flow still works afterwards.
Full table + how to run: `ATTACK-TEST.md`.

## Known limitations, continued (honest)

- **Distance-2 lookalikes CAN register.** The guard rejects Levenshtein ≤ 1
  only. A name exactly distance 2 from a real payee (e.g. `acme-qaz` vs
  `acme-pay`) registers successfully — `suggest()` flags it to the payer,
  but the chain does not block it. Test R2 locks this behaviour in.
  Widening the guard to distance 2 would reject legitimate nearby names
  and raise gas; it is a deliberate trade-off, not an oversight.
- **Homoglyphs beyond distance 1 are not caught on-chain.** The skeleton
  strips separators and case only; it does not map `0→o`, `1→l`, `rn→m`.
  A digit-swap at distance 1 IS caught (test R1); a two-character homoglyph
  swap is not. A confusable-skeleton at registration is listed as P2 work.
- **Token trust.** The checkout trusts its token contract (on Aevum: the
  official tUSD8). A malicious token could grief releases (tests C11/C12
  prove `NonReentrant` blocks theft, but a hostile token can still make a
  transfer revert). This is out of scope: the token is fixed at deploy.
- **Caps are per payer, not per device.** Two payers (or two wallets of one
  person) have separate budgets.
- **No third-party audit.** The review above is internal. The contracts are
  small (~330 lines total) and fully covered by tests, but "audited" must not
  be claimed until an external review happens.
- **Explorer verification unproven for this repo.** The starter-kit docs say
  the Aevum explorer cannot verify contracts; Parapet (another entrant)
  reports Blockscout verification works. We will attempt it at deploy and
  record the outcome in the README — see `DEPLOY-RUNBOOK.md`.

## Disclosure

Found a bug? Open a GitHub issue on the repo with steps to reproduce, or
contact the builder via the DoraHacks submission page. Do NOT open a public
issue with an active exploit against a deployed contract — report it
privately first and allow time to fix.
