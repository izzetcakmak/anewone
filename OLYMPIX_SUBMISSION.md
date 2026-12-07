# A NEW ONE: pre-audit review for Olympix

## 1. Summary

| | |
|---|---|
| Project | A NEW ONE (anewone.xyz), memecoin launchpad with a native USDC bonding curve on Arc |
| Date | 7 December 2026 |
| Review level | Max (Critical, High, Medium, Low, plus Informational) |
| Solidity compiler | 0.8.24 (`solc_version` in foundry.toml), optimizer on, 200 runs |
| Base commit | `9798e4d` (contract source last changed in `7ad07b9`) |
| Deployed instance | Arc mainnet `0x3DDA5AD5E74c658aff3d082AFe404a71615B1bc5` (chain 5042), built from the pre-review source below |

The contract has no upgrade path, so the fixes below are in the repository and apply to the next deployment. The instance already on Arc mainnet runs the pre-review code.

### Reviewed files

| Path | SHA-256 before the review | SHA-256 after the fixes |
|---|---|---|
| `src/ANewOne.sol` (contracts `ANewOne` and `ANewOneToken`) | `c18058b3c31639e39aebc395290e03e77123f7644cc8f8ac9e97dfd54053768b` | `be038596d01495f9f9e8230479cfea5461219b3574056df5deb5aac4c4a18eeb` |

Hashes are of the file as stored in git (LF line endings): `git show 9798e4d:src/ANewOne.sol | sha256sum` before, `git show 55c341f:src/ANewOne.sol | sha256sum` after. The fixes are in commit `55c341f70949d3bdc03ae7626814ece10559a26a`; the commit to scan is `429bc6833e77c8807761002adf08ed5997ed103f` (same contract source, one test bound corrected, see section 3).

Out of scope: `test/`, `script/`, `lib/` (vendored OpenZeppelin `Math`).

### Behavior changes made by the fixes

- `removeOwner` no longer requires the departing owner's balance to be zero. The unwithdrawn balance moves into a new `formerOwnerFees` total, stays the former owner's, and stays counted in `platformFees()` (F-01).
- `withdrawPlatformFees` is no longer limited to current owners. Any wallet withdraws only its own `ownerFees` balance, which only current and former owners can have. A non-owner with no balance now gets `"nothing"` instead of `"owner"`. The `onlyOwner` modifier is gone, since nothing else used it (F-01).
- `withdrawPlatformFees(address(0))` reverts with `"zero to"` (F-05).
- The owner set is capped at `MAX_OWNERS = 10`, and `addOwner` reverts with `"too many owners"` beyond it (F-04).
- `priceWad`, `quoteBuy` and `quoteSell` revert with `"unknown token"` for an address that is not a launched token, instead of failing on a division by zero or an underflow, or returning 0 (F-11).
- `ANewOneToken.totalSupply` is `immutable`. The getter and its value are unchanged (F-22).

## 2. Findings

| ID | Severity | Source | Title | File and line | Status | Fix or reason |
|---|---|---|---|---|---|---|
| F-01 | Medium | review | An owner with any unwithdrawn balance can never be removed: a lost key, an unwilling owner, or a 200 wei trade that credits them blocks `removeOwner` | `src/ANewOne.sol:860` (was 852) | Fixed | The balance moves to `formerOwnerFees` on removal and stays withdrawable by its owner. |
| F-02 | Medium | review | Holders of a graduated coin depend on the admin: the curve closes at graduation, `setMigrationsOpen` and `reopenCurve` are admin only, so an absent admin freezes both sells and the move into Uniswap | `src/ANewOne.sol:472`, `:488` | Open | A permissionless reopen after a longer delay changes intended behavior; this needs the founder's decision (section 4). |
| F-03 | Medium | review | `admin` is immutable with no transfer or recovery: if its key is lost the platform can never add or remove owners, open migrations or reopen curves; if it leaks, an attacker can add owners and take a share of every future platform fee | `src/ANewOne.sol:159` | Open | Fixed admin is a deliberate design choice; a two-step handover changes it (section 4). |
| F-04 | Low | review | Every trade loops over the whole owner set in `_creditPlatform`, and the set had no upper bound, so a long owner list makes every trade more expensive, up to the block gas limit | `src/ANewOne.sol:743`, `:879` | Fixed | `MAX_OWNERS = 10` enforced in `_addOwner`. |
| F-05 | Low | review + Slither (missing-zero-check) | `withdrawPlatformFees(to)` accepts `address(0)` and sends the owner's fees there | `src/ANewOne.sol:819` | Fixed | `require(to != address(0), "zero to")`. |
| F-06 | Low | review | A creator has one fee pot and one 7-day window across all of their tokens. Once the window passes, anyone can sweep the whole pot, including fees that accrued minutes earlier | `src/ANewOne.sol:762`, `:780` | Open | Per-accrual expiry changes the documented claim rule (section 4). |
| F-07 | Low | review | A pool for the token pre-initialised at a hostile price, with enough liquidity, makes `migrate` revert with `"pool price out of reach"` for as long as that liquidity stays | `src/ANewOne.sol:608` | Accepted risk | By design: the correction is capped at 2% of reserves so a mispriced pool is refused, not accepted. The admin can reopen the curve after `REOPEN_DELAY`, so holders can still trade. |
| F-08 | Informational | review | USDC sent to the contract through Arc's ERC-20 face (`0x3600...`) bypasses `receive()` and is unrecoverable: there is no sweep function | `src/ANewOne.sol:951` | Accepted risk | A sweep would be an admin path to the balance, which the design rules out. Only a sender's own mistake loses funds. |
| F-09 | Informational | review | The anti-snipe cap (2% of supply per wallet for the first 20 blocks) is per wallet, so many wallets can share out an early buy | `src/ANewOne.sol:140` | Accepted risk | A per-wallet cap is the intended scope. |
| F-10 | Informational | review | `claimCreatorFees` pays only `msg.sender`, so a creator contract that rejects native USDC can never claim; its pot expires to the platform after 7 days | `src/ANewOne.sol:790` | Accepted risk | Creator wallets normally accept native USDC. Adding a recipient argument changes the ABI that the deployed front end calls. |
| F-11 | Informational | review | `priceWad` divides by zero, `quoteBuy(x, 0)` underflows and `quoteBuy` returns 0 for an address that is not a launched token | `src/ANewOne.sol:899`, `:905`, `:915` | Fixed | Each view requires a known token and reverts with `"unknown token"`. |
| F-12 | Informational | review | A trade under 67 wei rounds its 1.5% fee to zero | `src/ANewOne.sol:411` | Accepted risk | Sub-cent amounts with no economic effect; the curve still rounds in its own favor. |
| F-13 | Informational | Slither (divide-before-multiply) | Division before multiplication in `_creditPlatform` (`amount / n` then `each * n`) and `_plan` (`raised / 1e12` then `* 1e12`) | `src/ANewOne.sol:750`, `:585`, `:601` | False positive | Deliberate truncation: the remainder is computed and credited, so no wei is lost. |
| F-14 | Informational | Slither (incorrect-equality) | Strict equality `amount == 0` in `_creditPlatform` | `src/ANewOne.sol:743` | False positive | An early return for an empty amount, not a balance check an attacker can steer. |
| F-15 | Informational | Slither (reentrancy-no-eth, reentrancy-benign) | State written after external calls in `sell`, `migrate`, `collectPoolFees`, `_openPool`, `_disposeLeftovers`, `_swap` | `src/ANewOne.sol:440`, `:512`, `:544`, `:608`, `:668`, `:685` | False positive | Every entry point is `nonReentrant`; the calls go to the contract's own `ANewOneToken`, which has no hooks, or to the Uniswap pool and position manager, which are verified against the immutable factory. The swap callback pays only the pool recorded in `swapPool`. |
| F-16 | Informational | Slither (unused-return) | `_openPool` ignores all `slot0()` values but the price | `src/ANewOne.sol:608` | False positive | Only `sqrtPriceX96` is needed. |
| F-17 | Informational | Slither (timestamp) | `block.timestamp` comparisons in the claim window, reopen delay and fee split | `src/ANewOne.sol:488`, `:762`, `:780`, `:790` | Accepted risk | The windows are 1 hour and 7 days; a few seconds of validator drift does not matter. |
| F-18 | Informational | Slither (pragma) | Two pragma ranges in use (`^0.8.24` here, `^0.8.20` in OpenZeppelin `Math`) | `src/ANewOne.sol:2` | Accepted risk | Both compile under the pinned 0.8.24. |
| F-19 | Informational | Slither (costly-loop) | `removeOwner` pops from storage inside a loop | `src/ANewOne.sol:860` | Accepted risk | Slither still reports it, but the loop is now bounded by `MAX_OWNERS` (F-04), caches the array length, and pops once before `break`. |
| F-20 | Informational | Slither (low-level-calls) | Low-level `call` for native USDC payouts in `sell`, `claimCreatorFees`, `withdrawPlatformFees` | `src/ANewOne.sol:462`, `:800`, `:825` | Accepted risk | Native USDC can only be sent this way; each call is checked, made after state updates and behind `nonReentrant`. |
| F-21 | Informational | Slither (cache-array-length) | `platformFees()` and `removeOwner` read `owners.length` on every loop pass | `src/ANewOne.sol:756`, `:860` | Fixed | The length is cached in a local. |
| F-22 | Informational | Slither (immutable-states) | `ANewOneToken.totalSupply` is never written after construction | `src/ANewOne.sol:11` | Fixed | Declared `immutable`. |

## 3. Tests

Command, run from the project root:

```
forge test
```

Test files:

- `test/OlympixReview.t.sol` (new): one test per fixed finding, named after its ID.
- `test/ANewOne.t.sol`: updated for F-01. `test_removeOwnerRequiresEmptyBalance` became `test_removeOwnerKeepsBalanceWithdrawable`; `test_nonOwnerCannotWithdrawOrAdmin` and `test_removeOwnerRevokesAccess` now expect `"nothing"`.
- Unchanged: `test/ANewOneAdversarial.t.sol`, `test/ANewOneAdversarialInvariant.t.sol`, `test/ANewOneInvariant.t.sol`, `test/ANewOneMigration.t.sol`, `test/ANewOneMigrationInvariant.t.sol`, `test/ANewOneMainnetFork.t.sol`.

Result: 8 test suites, **96 passed, 0 failed, 1 skipped** (97 total). Before the review: 7 suites, 86 passed, 0 failed, 1 skipped.

Coverage by finding:

| Finding | Tests |
|---|---|
| F-01 | `test_F01_removeOwnerWithUnwithdrawnBalance`, `test_F01_dustTradeCannotBlockRemoval`, `test_F01_formerOwnerWithdrawsOnlyOwnBalance`, `test_F01_readdedOwnerBalanceMovesBack`, `testFuzz_F01_ownerChurnKeepsBooks` (256 runs), `test_removeOwnerKeepsBalanceWithdrawable`; plus the solvency invariants in `ANewOneAdversarialInvariant.t.sol`, whose handler adds, removes and withdraws as owners |
| F-04 (bounds F-19) | `test_F04_ownerSetIsCapped` (also checks a trade with a full owner set stays under 400k gas) |
| F-05 | `test_F05_withdrawToZeroAddressReverts` |
| F-07 | `ANewOneMigration.t.sol`: the hostile pre-initialised pool cases that expect `"pool price out of reach"`, and the `reopenCurve` cases |
| F-11 | `test_F11_viewsRejectUnknownToken`, `test_F11_viewsUnchangedForKnownToken` |
| F-22 | `test_F22_immutableTotalSupplyReadsAsBefore` |
| F-02, F-03, F-06, F-09 | Current behavior pinned by existing tests: `test_ownersCanOnlyClaim_adminHoldsEveryPower`, the `"migration off"` and `reopenCurve` tests in `ANewOneMigration.t.sol`, `test_creatorFeeExpiresAfter7Days`, `test_sweepExpiredByAnyone`, `test_freshFeesNeverInheritExpiredWindow`, `test_antiSnipeCapInEarlyBlocks` |

`ANewOneMainnetFork.t.sol` is skipped unless an Arc mainnet RPC is configured.

Update, 8 Dec 2026: GitHub CI (forge 1.10.1) failed `test_F04_ownerSetIsCapped` at `55c341f`, measuring 403,152 gas against the test's fixed 400,000 bound (forge 1.7.1 passed it). Commit `429bc6833e77c8807761002adf08ed5997ed103f` makes the bound relative to the same trade on a one-owner platform. Only the test changed: `src/ANewOne.sol` and its hashes above are identical, so `429bc68` is the commit to scan.

## 4. Open items

**F-02: graduated holders wait on the admin (Medium).** When a coin graduates its curve closes, so holders can neither buy nor sell until it moves into Uniswap v3. Opening migrations and reopening a stuck curve are both admin-only. If the admin wallet is lost or inactive, every graduated coin stays frozen with its USDC inside the contract; the funds are not at risk of theft, but they are not reachable either. Decision needed: let anyone reopen a graduated curve after a longer delay (for example 7 days), or keep this admin-only and protect the admin key instead.

**F-03: the admin can never change (Medium).** The admin is the deployer, fixed for good on purpose, so control can never pass to another wallet. The flip side: a lost admin key freezes every admin action forever (and with it F-02), and a leaked key lets an attacker add owners and take a share of all future platform fees, with no way to remove them. The attacker could never touch curve reserves or anyone's existing balance. Decision needed: keep the fixed admin and hold its key in a hardware wallet or multisig before the next deployment, or add a two-step admin handover.

**F-06: creator fee window (Low).** A creator's fees from all of their coins collect in one pot, and the 7-day claim window starts when that pot first goes from empty to non-empty. After 7 days anyone can sweep the entire pot to the platform, including fees earned an hour before. A creator who claims at least weekly loses nothing. Decision needed: keep the rule as documented, or give each accrual its own window.

## 5. Audit Provenance

| Field | Value |
|---|---|
| Reviewer | Claude Code (Anthropic, model `claude-opus-5-5`), run locally in the founder's repository at the founder's request. This was not an Arc Studio session. |
| Prompt | The Canteen x Olympix pre-audit prompt, unmodified |
| Repository | github.com/izzetcakmak/anewone, base commit `9798e4d` |
| Scope | `src/ANewOne.sol` (`ANewOne`, `ANewOneToken`) |
| Manual review | Full read of every function at max level; the earlier internal review of 15 Sep 2026 (`0bc07dd`, not an external audit) was taken into account |
| Static analysis | Slither 0.11.6 (Python 3.14.0), all detectors, run before and after the fixes; results on `lib/` excluded |
| Tests | Foundry `forge` 1.7.1, solc 0.8.24 |
| Pre-review state | 86 passed, 0 failed, 1 skipped (mainnet fork) |
| Post-fix state | 96 passed, 0 failed, 1 skipped (mainnet fork); Slither results on `src/` 33 before, 29 after (missing-zero-check, immutable-states, cache-array-length and one timestamp result gone) |
| Earlier external audit or Olympix scan | None |
