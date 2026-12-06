# GAS.md — measured gas costs (PayeeCheck)

> Status: 7 Des 2026 — **measured** with `forge snapshot` (56 local tests
> passed, 0 failed). Numbers below are whole-test gas from `.gas-snapshot`
> (each test does setup + the measured call, so treat them as an upper bound
> on the single operation, not a pure opcode count). tQDAY gas price on
> Aevum testnet is ~1 gwei (testnet only).

## How to measure

```bash
forge snapshot                 # writes .gas-snapshot with per-test gas
forge test --gas-report        # per-function min/avg/max/median
```

Snapshot the tests that exercise each operation (suggested mapping):

| Operation | Test that measures it | Gas |
|---|---|---|
| `PayeeRegistry.register` (first name) | `PayeeRegistryTest::test_registerAndResolve` | 225,716 |
| `PayeeRegistry.register` (10th name — scan cost grows) | _add a loop test or read from snapshot_ | TBD (not measured — no loop test yet) |
| `PayeeRegistry.revoke` | `test_revokeAndReregister` (revoke + re-register, whole test) | 472,802 |
| `PayeeRegistry.setVerified` | `test_setVerifiedOnlyOwner` (whole test incl. revert checks) | 270,483 |
| `PayeeRegistry.resolve` (view) | — | 0 (view, no tx) |
| `PayeeRegistry.suggest` (view) | — | 0 (view, no tx) |
| `PayeeGuardCheckout.payByName` → escrow (first pay) | `test_firstPaymentToNewPayeeGoesToEscrow` | 268,378 |
| `PayeeGuardCheckout.payByName` → instant settle (allowlisted) | `test_allowlistedPayeeSettlesInstantly` | 226,879 |
| `PayeeGuardCheckout.payByName` → instant settle (known payee) | `test_escrowReleasePaysPayeeAndMarksKnown` (2nd pay + release, whole test) | 466,291 |
| `payByNameWithAuthorization` (gasless, escrow) | `test_gaslessPayFirstTimeGoesToEscrow` | 300,041 |
| `payByNameWithAuthorization` (gasless, settle) | `test_gaslessPayToAllowlistedPayee` | 287,779 |
| `releaseEscrow` | `test_escrowReleasePaysPayeeAndMarksKnown` (2nd pay + release, whole test) | 466,291 |
| `releaseEscrowAfterHold` | `test_escrowAutoReleaseAfterHold` | 335,702 |
| `refundEscrow` | `test_escrowRefundReturnsToPayer` | 304,190 |

## Comparisons to publish (once measured)

| Comparison | Why it matters | Result |
|---|---|---|
| Pay-by-name (escrow) vs pay-by-name (settle) | Cost of the first-payment protection | Escrow 268,378 vs settle 226,879 — protection costs ~41,500 gas (~18%) |
| Standard pay vs gasless pay (payer's gas) | Gasless payer pays **0** gas; relayer pays the tx — report the relayer's cost | Payer 0; relayer 300,041 (escrow) / 287,779 (settle) |
| Register 1st vs 10th vs 50th name | The O(names) distance-1 scan cost — the scaling limit of the registry | TBD (no loop test yet — honest gap, not estimated) |
| Our guarded pay vs the starter kit's plain `Checkout.sol` pay | The price of the CoP checks | TBD (starter-kit baseline not measured — honest gap) |

## Notes

- All numbers are Foundry local (anvil) gas, not testnet gas — same code,
  same EVM version (Shanghai), but report them as local measurements and
  add testnet tx receipts after deploy.
- Optimizer: on, 200 runs (`foundry.toml`). Do not change optimiser settings
  between measurements.
- Aevum testnet gas token is tQDAY at ~1 gwei: 1M gas ≈ 0.001 tQDAY.
  At that price, gas cost is a credibility number, not a user-cost problem —
  say so explicitly when publishing the table.
