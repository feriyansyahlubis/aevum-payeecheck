# ATTACK-TEST.md — adversarial corpus for PayeeCheck

> Status: 7 Des 2026. Corpus WRITTEN but **NOT YET RUN** — the file
> `test/Adversarial.t.sol` was drafted from the contract sources and must pass
> `forge test` before it is committed. Run status below is therefore `TBD`
> for every new case; update this table with real results after the run.
> Live (on-chain, post-deploy) attack run: NOT yet done — needs the deployed
> contracts (see `DEPLOY-RUNBOOK.md` step 8).

## How to run

```bash
forge test --match-contract AdversarialTest -vv
forge test              # full suite: 31 existing + 25 new = 56 local tests
forge test --fork-url https://rpc-test.qday.info --fork-block-number <recent>  # + 3 fork tests
```

## Coverage map — already covered by the EXISTING suites (not repeated here)

| Area | Existing test |
|---|---|
| Unknown name reverts | `PayeeGuardCheckoutTest::test_payUnknownNameReverts` |
| First pay → escrow; release; refund | `test_firstPaymentToNewPayeeGoesToEscrow`, `test_escrowReleasePaysPayeeAndMarksKnown`, `test_escrowRefundReturnsToPayer` |
| Release only by payer; hold not expired; auto-release after 24h | `test_escrowReleaseOnlyByPayer`, `test_escrowHoldNotExpired`, `test_escrowAutoReleaseAfterHold` |
| Allowlist settles instantly; per-tx cap; daily cap; paymentId reuse (same payer) | `test_allowlistedPayeeSettlesInstantly`, `test_perTxCapEnforced`, `test_dailyCapEnforced`, `test_paymentIdCannotBeReused` |
| Gasless happy paths + gasless replay | `test_gaslessPayToAllowlistedPayee`, `test_gaslessPayFirstTimeGoesToEscrow`, `test_gaslessReplayFails` |
| Gasless payee substitution (AUDIT-A) | `AuditPoC::test_auditA_gaslessPayeeSubstitutionReverts` |
| Shared paymentId across payers (AUDIT-B) | `AuditPoC::test_auditB_samePaymentIdDifferentPayers` |
| Refund restores daily cap (AUDIT-C) | `AuditPoC::test_auditC_refundRestoresDailyCap` |
| Revoked-name signature replay (AUDIT-D) | `AuditPoC::test_auditD_revokedNameCannotBeReplayed` |
| Registry: wrong signer, bad names, duplicate, skeleton, distance-1, suggest, revoke, setVerified | `PayeeRegistryTest` (11 tests) |
| Full demo flow as a test | `EndToEndTest::test_demoFlow`, `test_refundFlow` |

**Counting note (7 Des 2026):** the build workspace `STATUS.md` says "27/27
unit tests", but counting the test functions in source gives 31 local
(11 Registry + 14 Checkout + 4 AuditPoC + 2 EndToEnd) + 3 fork = 34 total,
which matches `JUDGING.md`. The "27" predates the AuditPoC suite. Re-verify
with a real `forge test` run — do not quote either number until then.

**Boundary note (7 Des 2026):** `test_registerAllowsDistanceTwo` is
MISNAMED — its example "acme-corp" is in fact Levenshtein distance **4**
from "acme-pay", not 2, so the existing suite never tested the distance-2
boundary. New case R2 below tests the true boundary ("acme-qaz", distance
exactly 2). Consider renaming the old test to `test_registerAllowsDistantName`.

## New adversarial corpus — `test/Adversarial.t.sol` (25 cases)

Expected result for every case: **attack fails** (revert / no funds moved)
and the legitimate flow still works afterwards.

### Registry (R1–R10)

| ID | Attack | Expected | Result |
|---|---|---|---|
| R1 | Register homoglyph digit-swap `acme-p4y` (distance 1) | Revert `TooSimilar("acme-pay")` | TBD |
| R2 | Register `acme-qaz` (distance EXACTLY 2) | Registration SUCCEEDS (documented residual risk); `suggest("acme-pay")` flags it | TBD |
| R3 | Claim a name for `address(0)` | Revert `BadSignature` | TBD |
| R4 | Replay a registration signature made for a DIFFERENT registry contract | Revert `BadSignature` (EIP-712 domain binds the contract) | TBD |
| R5 | Use a signature for "acme-pay" to register "acme-shop" | Revert `BadSignature` (struct commits to the name) | TBD |
| R6 | One owner registers two names | Both exist; latest wins as primary name (behaviour lock) | TBD |
| R7 | Admin revokes someone else's name | Succeeds — documented centralisation trust assumption | TBD |
| R8 | Verify an unknown name; un-verify a known name | `NotFound` revert; un-verify works | TBD |
| R9 | 3-char name vs 33-char name | 3-char registers; 33-char reverts `InvalidName` | TBD |
| R10 | Re-list an ADMIN-revoked name with its old signature; then with a fresh signature | Old sig reverts `BadSignature`; fresh sig succeeds | TBD |

### Checkout (C1–C15)

| ID | Attack | Expected | Result |
|---|---|---|---|
| C1 | Pay amount 0 | Revert `ZeroAmount` | TBD |
| C2 | Gasless pay over the per-tx cap (101 tUSD8) | Revert `ExceedsPerTxCap` (cap applies to the gasless path too) | TBD |
| C3 | Fill the daily cap via gasless pays, then one more | 6th reverts `ExceedsDailyCap` | TBD |
| C4 | Gasless pay with an EXPIRED EIP-3009 authorisation | Revert at the token | TBD — see note below |
| C5 | Gasless pay with a signature from the WRONG key | Revert; payer loses nothing | TBD |
| C6 | Sign 25 tUSD8, submit 30 tUSD8 | Revert (signature commits to the value) | TBD |
| C7 | Sign the nonce for bob, submit carol's name | Revert (nonce binds the resolved payee) | TBD |
| C8 | Double release / refund-after-release / unknown escrow | Revert `EscrowNotHeld` / `EscrowNotFound`; funds move exactly once | TBD |
| C9 | Payee or stranger refunds someone else's escrow | Revert `NotEscrowPayer`; funds stay held | TBD |
| C10 | Pay after the daily cap is hit, then next UTC day | Reverts today; succeeds tomorrow (cap resets) | TBD |
| C11 | Malicious token re-enters `releaseEscrow` mid-transfer | Release reverts (`NonReentrant`); escrow stays Held; succeeds after disarm | TBD |
| C12 | Malicious token re-enters `payByName` mid-transfer | Payment reverts atomically (no id/cap consumed); succeeds after disarm | TBD |
| C13 | Reuse a `paymentId` across the standard → gasless paths | Revert `PaymentAlreadyUsed` | TBD |
| C14 | Non-owner calls `setAllowlisted` / `setCaps`; zero-address allowlist / constructor | Revert (owner-only / `ZeroAddress`) | TBD |
| C15 | Auto-release after 24h, then pay again | Payee marked known; next payment settles instantly | TBD |

### C4 note — mock dependency

C4 relies on the TOKEN enforcing the EIP-3009 validity window
(`validBefore`). The real tUSD8 does this; whether `MockUSD8` does was not
verified when the test was drafted. If C4 fails against the mock, that is a
MOCK gap, not a contract bug — move C4 to the fork suite and run it against
the real tUSD8 (`forge test --match-test test_adv_expiredGaslessAuthorizationReverts --fork-url https://rpc-test.qday.info`).
Do not weaken the test to make it pass against the mock.

## Live attack run (post-deploy — NOT done)

After deploy, re-run the corpus against the DEPLOYED contracts with `cast`
and record tx hashes here (same pattern as Parapet's on-chain attack run):

| Live case | Tx hash | Explorer link | Result |
|---|---|---|---|
| Register typosquat `acme-p4y` → revert | _TBD_ | _TBD_ | TBD |
| Pay typo name → revert | _TBD_ | _TBD_ | TBD |
| Gasless pay with substituted name → revert | _TBD_ | _TBD_ | TBD |
| Escrow release before 24h by payee → revert | _TBD_ | _TBD_ | TBD |
| Replay `paymentId` → revert | _TBD_ | _TBD_ | TBD |
