# A NEW ONE: response to the Olympix BugPoCer scan

| | |
|---|---|
| Report | BugPoCer Lite Scan, full scan, generated 8 December 2026 15:37 UTC |
| Scanned commit | `429bc6833e77c8807761002adf08ed5997ed103f` |
| Fixes in | `8674a4e` to `a6f3212` (six commits, listed under Test run) |
| Response date | 21 December 2026 |
| Contact | Izzet Cakmak, Founder, A NEW ONE |

Thank you for the scan. Every one of the 18 findings is answered below, grouped by the six issues the report names.

**Verdicts: 14 true positives, fixed; 4 design decisions, with the mitigation strengthened by the fixes.**

**Update, 28 December 2026: the fixed contract is deployed on Arc mainnet at `0x29273Ad9DffC9a633C838A3711FB45bC75dD6535`, and new coins launch there.**

The contract has no upgrade path, so the first instance on Arc mainnet (`0x3DDA5AD5E74c658aff3d082AFe404a71615B1bc5`) keeps running the scanned code, and its 14 coins stay on it. The section on the live deployment, below, covers what that means for each finding today.

## Summary

| Report section | Issue | Severity | Sites | Verdict | Status |
|---|---|---|---|---|---|
| 5.1.1 | Graduated holder exit depends solely on immutable admin | Medium | 7 (a to g) | True positive | Fixed |
| 5.1.2 | Hostile pre-initialised pool makes migrate revert | Medium | 3 (a to c) | Design decision | Mitigation strengthened |
| 5.1.3 | Creator fee expiry anchored to first accrual of pot | Medium | 5 (a to e) | True positive | Fixed |
| 5.1.4 | Unguarded leftover buyback pushes migrated pool price beyond tolerance | Medium | 1 | True positive | Fixed |
| 5.2.1 | Creator fee claim reverts for non-receiving creator, pot expires | Low | 1 | Design decision | Acknowledged |
| 5.2.2 | Mistakenly sent NFTs permanently stuck in platform contract | Low | 1 | True positive | Fixed |

## 5.1.1 Graduated holder exit depends solely on immutable admin

**Verdict: true positive, all seven sites (a to g). Fixed.**

We had flagged this ourselves as open item F-02 in `OLYMPIX_SUBMISSION.md`, and the PoC settles it: holders' only way out of a graduated coin should not depend on one key staying alive.

**Fix.** `reopenCurve` is no longer `onlyAdmin`. The admin may still reopen a graduated, unmigrated curve from `REOPEN_DELAY` (1 hour) after graduation. Any wallet may do so from the new `PUBLIC_REOPEN_DELAY` (7 days). The curve then trades as before until `migrate` succeeds. Reopening still moves no funds and changes no price.

The report's alternative, requiring that migration actually be unavailable before a reopen, is not needed: a reopened curve can still migrate once its reserve is at or above the target, so reopening never blocks the move into Uniswap.

**Tests:** `test_O511_anyoneReopensAfterPublicDelay`, `test_O511_adminStillReopensAfterAnHour`, `test_O511_reopenedCurveStillMigrates`, plus the updated `test_adminReopensAGraduatedCurveAfterAnHour`.

## 5.1.2 Hostile pre-initialised pool makes migrate revert

**Verdict: design decision, all three sites (a to c). Mitigation strengthened by the 5.1.1 fix.**

Refusing to migrate into a pool that cannot be brought within tolerance is intended. A migration can wait; a mispriced pool cannot be taken back. Accepting it, or correcting it beyond the 2% budget, would let parked liquidity sell to or buy from the holders' reserves at a hostile price. This was documented as F-07.

What the report shows, correctly, is that the only exit during such a block was the admin's `reopenCurve`. With the 5.1.1 fix that exit no longer depends on the admin: anyone can reopen the curve after `PUBLIC_REOPEN_DELAY`. The block also costs the attacker: anyone can trade the pool back to the curve price at a profit and then migrate. `test_foreignLiquidityTooDeep_migratesOnceArbitraged` shows this path.

The gas-griefing variant (c, thin ticks) is the same case: the revert is atomic, no funds move, and the same two exits apply.

## 5.1.3 Creator fee expiry anchored to first accrual of pot

**Verdict: true positive, all five sites (a to e). Fixed.**

This was our open item F-06. The PoCs show a pot that is still earning can lose fees that are minutes old.

**Fix.** Every creator fee now restarts the 7-day window (`creatorFeeSince` is set on each accrual, not only when the pot goes from empty to non-empty). A pot expires only after 7 days with no new fee and no claim, so every fee in an expiring pot is at least `CLAIM_WINDOW` old. That meets the report's requirement that only fees older than the window can be swept, without per-tranche storage.

`sweepExpired`, the expiry inside `_splitFee` and a late `claimCreatorFees` all read the same moving deadline.

**Tests:** `test_O513_freshFeesKeepThePotAlive`, `test_O513_aPotLeftAWeekAfterItsLastFeeStillExpires`, `test_O513_deadlineMovesWithEachFee`, plus the updated `test_claimWindowSemantics`.

## 5.1.4 Unguarded leftover buyback pushes migrated pool price beyond tolerance

**Verdict: true positive. Fixed.** This one we missed in our own review. Thank you for the PoC.

**Reproduction.** Before the fix, our fuzz test `testFuzz_O514_poolOpensWithinTolerance` found a hostile pool that left the migrated pool 2.28% off the curve's price, against the 1% the tolerance allows on price. That matches the mechanism in the report.

**Fix, in `_disposeLeftovers`.** Leftover USDC still stays with the holders, never with the platform, but it can no longer move the price away from the curve's:

1. The buyback has a price limit: the curve's own price (`m.target`). It buys back towards that price and stops there. If the pool already sits at or past it, there is no buyback.
2. Whatever USDC is left after that goes into the migration's own position through `increaseLiquidity`, paired with unsold tokens from the burn pile at the pool's current price. A deposit does not move the price.
3. `migrate` now checks `_within(slot0, target)` once more after every step, so the tolerance covers the price the migration leaves behind, not only the correction swap.

The `Migrated` event now reports what went into the position across both steps.

**Tests:** `testFuzz_O514_poolOpensWithinTolerance` (hostile price 1.1x to 3x, foreign liquidity from 10 to 400 USDC of curve buys, both token orderings), `test_O514_reportCase_token0` and `test_O514_reportCase_token1` (the report's 2x case). All three failed before the fix and pass after. The existing migration suite, including `test_foreignLiquidityAbovePrice_leftoverUsdcIsBoughtBackNotKept` and the exact-books checks, passes unchanged.

## 5.2.1 Creator fee claim reverts for non-receiving creator, pot expires

**Verdict: design decision. Acknowledged.**

This is our accepted risk F-10. Only a creator that launched from a contract unable to receive native USDC is affected, and the report agrees this harms only that user's own setup. Adding a recipient argument would change the ABI our front end calls. We may add a `claimCreatorFeesTo(address)` alongside the existing function in the next deployment.

## 5.2.2 Mistakenly sent NFTs permanently stuck in platform contract

**Verdict: true positive (Low). Fixed.**

`onERC721Received` now accepts an NFT only from the Uniswap position manager the contract was built with, which is the one NFT it is meant to hold. Every other `safeTransferFrom` reverts with `"nft"`, so the sender keeps the NFT. On a deployment without Uniswap it refuses everything.

A plain `transferFrom` does not call the hook, so that path still cannot be stopped. A rescue function is still ruled out on purpose: any path that moves an NFT out could also move the position.

**Tests:** `test_O522_positionNftIsAccepted`, `test_O522_strayNftIsRefused`, `test_O522_noNftAcceptedWithoutUniswap`.

## Mutation testing

The report scores the suite at 49% (106 of 217 mutants killed). Most survivors sit in the migration code, and the reason is the environment, not the tests: the migration tests deploy Uniswap v3 from bytecode fixtures under `test/fixtures`, which `foundry.toml` grants read access to, and in the scan's run they could not load them, so none of those tests ran.

We re-ran every surviving mutant from the report's CSV against commit `429bc68`, applying each one to the source and running the full suite except the invariant tests:

| Test suite | Killed | Score |
|---|---|---|
| Scan result | 106 / 217 | 49% |
| Same commit, migration tests running | 163 / 217 | 75% |
| Plus the tests added after the scan (events, curve and fee arithmetic) | 188 / 217 | 87% |

The 29 mutants that still survive:

- **7 remove `nonReentrant`.** No path in the contract re-enters today, so only a purpose-built attacker contract could tell them apart. We list this as a follow-up.
- **3 change `storage` to `memory`** in functions that only read the struct. These are equivalent mutants: the behaviour is identical.
- **4 change a constant by one step** (`MAX_OWNERS`, `SQRT_PRICE_TOLERANCE_BPS`, `MAX_CORRECTION_BPS`, `REOPEN_DELAY`). The tests read these values from the contract rather than pinning them, so a changed value goes unnoticed. Pinning them is a small follow-up.
- **5 remove emits** on migration and creator fee expiry paths, which the new event tests do not reach yet.
- **10 change logic.** Six are in the leftover buyback that the 5.1.4 fix rewrote and one in the `onERC721Received` return value that the 5.2.2 fix rewrote. The other three are in the price tolerance arithmetic (two) and the rounding-up division helper (one).

## The live deployment

The fixed contract went live on 28 December 2026. Before the deployment the migration suites, the 5.1.4 report case and its fuzz test included, passed on a fork of Arc mainnet against Uniswap's own deployment, and the deployed runtime bytecode was compared with the tested build and matches.

The first platform still runs the scanned code, so 5.1.1 to 5.1.4 keep applying to the 14 coins launched on it. Its state on 21 December 2026 (block 37,575,783), read from the chain:

- Migrations are open.
- None of the 14 launched coins has graduated. The closest, $NOAH, holds 422 USDC of the 5,000 USDC target.
- No Uniswap v3 1% pool exists yet for any of the 14 coins.

So no coin is exposed to 5.1.4 or 5.1.2 today. For any coin approaching graduation on that contract, we will check whether its pool has been created ahead of the migration. If one has, the admin closes migrations (`setMigrationsOpen(false)`) until the pool is back at the curve price.

## Test run

On the fixed code, Foundry 1.7.1 with `via_ir`: **116 tests passed, 0 failed, 1 skipped** (117 in total). The skipped test is the Arc mainnet fork test, which runs only when a mainnet RPC is set. The suite includes the stateful invariant tests on platform books, fee accounting and migration.

Each fix is a separate commit with its own tests. Every commit in the series builds and passes the unit and fuzz tests on its own; the full suite, invariants included, was run on the last one:

| Commit | Change |
|---|---|
| [`8674a4e`](https://github.com/izzetcakmak/anewone/commit/8674a4e) | 5.2.2: accept only the Uniswap position NFT |
| [`e454d46`](https://github.com/izzetcakmak/anewone/commit/e454d46) | 5.1.3: every creator fee restarts the claim window |
| [`fccf8fb`](https://github.com/izzetcakmak/anewone/commit/fccf8fb) | 5.1.1: anyone may reopen a graduated curve after 7 days |
| [`0a37c2b`](https://github.com/izzetcakmak/anewone/commit/0a37c2b) | 5.1.4: leftover buyback stops at the curve price |
| [`1565da2`](https://github.com/izzetcakmak/anewone/commit/1565da2) | Event coverage and mutation gap tests |
| [`a6f3212`](https://github.com/izzetcakmak/anewone/commit/a6f3212) | Build with `via_ir` (contract size, see below) |

**Contract size.** The fixes took the runtime bytecode to 25,343 bytes, past the 24,576-byte limit (EIP-170), which Arc enforces as Ethereum does. No `optimizer_runs` value brings it under. The project now compiles with `via_ir`, which brings it to 23,752 bytes with no source change. The test results above are from the `via_ir` build. One test needed `vm.getBlockTimestamp()` in place of `block.timestamp` after `vm.warp`, which is a known `via_ir` behaviour in Foundry tests.

Slither 0.11.6 on the fixed contract reports nothing new beyond the categories already reviewed in `OLYMPIX_SUBMISSION.md`. The new code adds strict equality checks against zero and `slot0` reads that use only the price, both intended.
