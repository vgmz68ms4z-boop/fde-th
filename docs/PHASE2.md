# Phase 2 — C-Chain ERC-20 as the L1 native gas token (ICTT) — plan + adversarial review

> Single source for Phase-2 planning + build (supersedes the earlier `PHASE2-PLAN.md` +
> `PHASE2-REVIEW.md` scratch files). **Status: ✅ COMPLETE & VERIFIED** — gate passed on the
> running Phase-1 L1 (no re-genesis). Designed, adversarially reviewed twice, then built;
> essential (blocking) fixes folded in; operational guards from the re-review added. All claims
> verified against pinned source in `/opt/fde/repos` (citations inline).

## Results (as built)
Reproduce: `phase2/deploy-teleporter.sh` → `phase2/deploy-ictt.sh` → `phase2/start-relayer.sh`
(tmux `relayer`) → `phase2/register-collateralize.sh` → `phase2/verify.sh`. Addresses persisted in
`run/env.sh`; bridge with `phase2/bridge.sh <recipient> <amountWei>`.

| Piece | Address / value |
|---|---|
| TeleporterMessenger (both chains) | `0x68D42653C8455969EDae4F89281f4b9Ed3E9080d` |
| TeleporterRegistry — C-Chain / L1 | `0x17ab0535…3e25` / `0xe822487a…063d` |
| Cash ERC-20 (ExampleERC20, 18-dec, supply 1e28, held by ewoq) | `0x5aa01b3b…c70e` |
| ERC20TokenHome (C-Chain) | `0x5db9a762…43a9` |
| NativeTokenRemote (L1, Native-Minter enabled) | `0x75997e50…63c8` |
| `initialReserveImbalance` / collateral locked | `1e26` |
| Relayer key (tmux `relayer`) | `0x49C98355…f3BF` |

**Gate result (`phase2/verify.sh`):** fresh payee `0xf785…4730` started at 0 native; bridging 5
cash C→L1 minted exactly 5 native; the payee then sent an L1 tx and was debited
`value + gasUsed·effectiveGasPrice` to the wei (`1000021000000021000`). Cross-checks:
`getTotalMinted` Δ = home cash-locked Δ = `5e18`; `getIsCollateralized() == true`.

## Goal / gate
Make the C-Chain 18-dec "tokenized cash" ERC-20 the L1's **native gas token** via ICTT
(`ERC20TokenHome` on C-Chain ↔ `NativeTokenRemote` on L1 + ICM relayer). **Done-when:** an L1 tx
demonstrably pays its gas from a *bridged* balance — an account funded only by bridging cash, then
spending that native on gas. Built on the **running** Phase-1 L1 (chainId 99001); **no re-genesis**
(a subnet converts only once).

## Essential decisions
1. **18-dec cash** ⇒ `tokenMultiplier=1`, `multiplyOnRemote=false`; bridging is the identity and
   `collateralNeeded == initialReserveImbalance` exactly (`TokenScalingUtils.sol:45-57`,
   `TokenHome.sol:199-201`). No scaling, no dust.
2. **Keep the running L1.** No genesis change; `NativeTokenRemote` is granted minter rights at
   runtime via the Native Minter precompile `setEnabled` (deployer is the genesis minter admin).
3. **C-Chain operator + cash holder = `ewoq`** *(fix B1)*. The dedicated deployer (`0x09489ada…`)
   has **no C-Chain balance** (funded only in the L1 genesis); `ewoq` is pre-funded `1e30` wei on
   the tmpnet C-Chain (`avalanchego/tests/fixture/tmpnet/genesis.go:116-122`). ewoq deploys
   `ExampleERC20` + `ERC20TokenHome`, funds the keyless Teleporter deployer + the relayer on the
   C-Chain, and runs `approve`/`addCollateral`/the demo `send`.
4. **Cash supply for all three roles** *(user requirement)*: deploy **ExampleERC20 from ewoq** —
   constructor mints **`1e28` wei** to the deployer, 18 decimals, accepted as plain `IERC20`
   (`icm-contracts/avalanche/mocks/ExampleERC20.sol:24-26`; `ERC20TokenHome` only needs `IERC20`).
   ewoq then holds 1e28 cash:
   - lock **`1e26`** as collateral (backs the pre-bridge genesis native);
   - ~**`9.9e27`** remains free. Each later C→L1 bridge independently locks its own cash on the home
     (`TokenHome._prepareSend`/`_deposit`, per-remote `_transferredBalances`), so the same supply
     funds **gas** (P2), **staking** (P3: bridge cash→native, stake as `msg.value`), and
     **settlement** (P4: payer bridges cash→payee native) with ~100× margin.
5. **`initialReserveImbalance` = the L1's circulating native at registration** *(fix A1)*.
   Authoritative value = the genesis alloc = **`1e26` wei (100,000,000 native)** — the single
   `alloc` entry in `phase1/genesis.json`, and **no native was minted in Phase 1** (no
   `mintNativeCoin` in any phase-1 script). **Fund all Phase-2 infra native (keyless deployer 10
   native; relayer L1 gas) by plain transfers from the deployer's genesis balance — never
   `mintNativeCoin`** — so circulating native stays exactly `1e26` and the bridge is
   **reserve-exact** (`NativeTokenRemoteUpgradeable.sol:311-316`: any out-of-band mint is
   permanently unbacked). It is immutable once constructed (`:170`), so set it right the first time;
   sanity-check by summing known balances (deployer + keyless + relayer + ewoq-on-L1) == `1e26`
   before deploying the remote.
6. **Relayer (one binary, tmux, dedicated key)** *(fixes B2/C1 + re-review)*:
   - Funded **before startup** by transfers — C-Chain from ewoq, L1 from the deployer — verify both
     balances (it pays gas to *deliver* C→L1 and L1→C; this is a required pre-step, not implicit).
   - Embeds the signature-aggregator (`relayer/application_relayer.go`); inherits the single-node
     bootstrap limit (G7d). Set `allow-private-ips: true` and `manually-tracked-peers` = **both**
     primary nodes (node0 **and** node1 — equal stake, so 1/2 = 50% < 67% quorum ⇒ **both
     required**) so it reaches ≥67% stake on the **primary network** (signs C→L1) and the **L1
     subnet** (signs L1→C). Tracked subnets are auto-derived from source/dest entries
     (`relayer/config/config.go:279-289`); `requirePrimaryNetworkSigners=false` is set in genesis.
   - `p-chain-api` + `info-api` = `NODE_URI` (both required — validated unconditionally,
     `relayer/config/config.go:114-119`).
   - Bidirectional: C-Chain and L1 each as **source** (needs `rpc-endpoint`, **`ws-endpoint`**
     `ws://…/ext/bc/<id>/ws` — required `source_blockchain.go:44-45`, and `message-contracts:
     {0x68D4…080d: {message-format: teleporter, settings: {reward-address: <relayerEVM>}}}` —
     reward-address required `messages/teleporter/config.go:16-28`) and **destination** (needs
     `account-private-key` = relayer key, `block-gas-limit` > 200_000).

## Build steps
- **A. Teleporter (both chains)** → `phase2/deploy-teleporter.sh`. Per chain: assert keyless deployer
  `0xB845…5086` `cast nonce == 0`; fund it with **10 native (`1e19` wei)** — C-Chain from ewoq, L1 by
  **transfer** from the deployer (not mint); `cast publish` the pre-signed tx (validated
  non-underpriced: 2500 gwei ≫ L1 `minBaseFee` 1 gwei, gas 4M < 20M block —
  `deployment_utils.go:25,41`). Deploy `TeleporterRegistry [(1, 0x68D4…080d)]` per chain.
  **Hard guard immediately after:** `cast code 0x68D4…080d` non-empty on **both** chains
  (registry doesn't validate the messenger has code — `TeleporterRegistry.sol:189-220`).
- **B. ICTT + token** → `phase2/deploy-ictt.sh`.
  - C-Chain (ewoq): deploy `ExampleERC20`; deploy `ERC20TokenHome(registry_C, ewoq, 1, cash, 18)`
    (`minTeleporterVersion=1` matches registry `latestVersion=1` — ok,
    `TeleporterRegistryAppUpgradeable.sol:125-127`).
  - L1 (deployer): sanity-check circulating native == `1e26`; deploy
    `NativeTokenRemote(settings{registry_L1, deployer, 1, cChainBID, homeAddr, 18}, "CASH",
    1e26, 0)`. Then (after asserting the remote has code) `setEnabled(remote)` on the Native Minter
    precompile and **assert** `readAllowList(remote)` returns the enabled role (`0x…02`).
  - `cChainBID` via `info.getBlockchainID{alias:"C"}` (Avalanche ID ≠ EVM chainId); C-Chain RPC =
    `${NODE_URI}/ext/bc/C/rpc`.
- **C. Relayer** → `run/relayer-config.json` + tmux `relayer` (config per decision 6; fund relayer
  first). Sanity: logs show connected-stake ≥ quorum on both signing subnets.
- **D. Register + collateralize** → `phase2/register-collateralize.sh`:
  `registerWithHome(feeInfo=0)` on L1 → poll home `getRemoteTokenTransferrerSettings(l1BID,remote)`
  until `registered && collateralNeeded>0` → `approve(home, collateralNeeded)` +
  `addCollateral(l1BID, remote, collateralNeeded)` (pulls via `transferFrom`,
  `ERC20TokenHomeUpgradeable.sol:142-158`) → poll `collateralNeeded==0` (else `send` reverts
  `"collateral needed for remote"`, `TokenHome.sol:764-765`). Each hop time-bounded so a stalled
  relayer surfaces. `_isCollateralized` flips on the **first** home→remote send (step E), not on
  `addCollateral` (`TokenRemote.sol:193,345-348`).
- **E. Demo + verify** → `phase2/bridge.sh` + `phase2/verify.sh`: fresh L1 payee **P** (assert 0
  native); ewoq `approve` + `send({dest=L1, destTransferrer=remote, recipient=P, primaryFee=0,
  secondaryFee=0, multiHopFallback=0, requiredGasLimit=200_000}, amt)`
  (`TokenTransferrerTests.t.sol:49`); poll P native == amt; **P sends an L1 tx**. Assert (reading
  `gasUsed`+`effectiveGasPrice` from the **receipt**): P debit == `value + gasUsed*effectiveGasPrice`
  (gas from the bridged balance); `NativeTokenRemote._totalMinted == Σ bridged`;
  `cash.balanceOf(home) == 1e26 + Σ bridged`; `getIsCollateralized() == true`.

## Files
- **New:** `phase2/{deploy-teleporter,deploy-ictt,register-collateralize,bridge,verify}.sh`,
  `run/relayer-config.json`, `tools/set-minter-enabled.sh`.
- **Modify:** `run/env.sh` — append `C_RPC`, `C_WS`, `C_BLOCKCHAIN_ID`, **`NODE1_ID`/`NODE1_STAKE`**
  (capture node1 from its `process.json`; ports are dynamic — G4), teleporter/registry/token/home/
  remote addrs, `INITIAL_RESERVE_IMBALANCE`, `RELAYER_PK`/`RELAYER_EVM`. Refresh node URIs at
  Phase-2 start in case the network restarted (G4).
- **Reuse:** `contracts/` ICTT sources + `ExampleERC20`; `tools/{_common,mint-native,balance,send,
  watch}.sh`; pinned `icm-relayer` + `signature-aggregator` binaries.

## Cross-phase guarantees (validated)
- **Phase 1:** running chain kept; no re-genesis (rejected "shrink genesis" — would force
  re-conversion). ✓
- **Phase 3 (PoS):** stake held as `msg.value` (not minted); rewards **minted** via the Native
  Minter (`NativeTokenStakingManager.sol:112-114`) ⇒ the invariant is **bridge-reserve-exact**, not
  total-supply 1:1 (rewards are deliberate separate issuance; the StakingManager will itself need
  `setEnabled`, same pattern as the remote). The 2nd L1 validator grows the L1 signing set ⇒ revisit
  the relayer `manually-tracked-peers`/quorum then. Cash headroom (decision 4) funds the stake. ✓
- **Phase 4 (settlement):** full collateralization keeps native→cash **redemption solvent**; reuses
  the **same** `NativeTokenRemote` (a bridge transfer to a distinct payee), no second remote needed;
  payer = a C-Chain account funded with cash from ewoq (payer ≠ payee). ✓

---

# Adversarial re-review (rev 2) — verdict

Three parallel agents re-attacked the revised plan over the pinned source (economics/token sizing;
relayer/warp infra; sequencing/tmpnet ops), instructed to find blocking holes.

**Verdict: no new architectural blockers.** The design holds; the re-review's value was **operational
hardening**, all folded into the decisions/steps above:

| Item | Type | Where folded |
|---|---|---|
| Relayer must be **funded before startup** on both chains (transfers) | blocking-op | decision 6, step C |
| `p-chain-api` + `info-api` are **required** (unconditional validation) | blocking-op | decision 6 |
| **node1 identity** must be exported for `manually-tracked-peers` | blocking-op | Files / `run/env.sh` |
| Both primary nodes needed for 67% (equal 50/50 stake) | blocking-op | decision 6 |
| `ws-endpoint` + `reward-address` required per source | blocking-op | decision 6 |
| Keyless deployer **nonce==0** guard before `cast publish` | op guard | step A |
| `cast code` assert right after deploy; `readAllowList==enabled` after `setEnabled` | op guard | steps A/B |
| Refresh dynamic node ports at Phase-2 start (G4) | op guard | Files |
| `initialReserveImbalance` = `1e26` (authoritative = genesis alloc; sum-balances sanity) | clarification | decision 5 |
| Fund infra by **transfer not mint** (no out-of-band native) | already in plan | decisions 4/5, step A |

**Reconfirmed safe (no change needed):** 18/18 identity scaling; transfers never mint (only
`_withdraw`/`reportBurnedTxFees` mint, and reward%=0 mints nothing — `NativeTokenRemoteTests.t.sol:345`);
`requirePrimaryNetworkSigners=false` verifies both directions against the L1 set; `minTeleporterVersion=1`
== registry `latestVersion`; per-remote collateral accounting lets one cash supply fund all roles;
single relayer key is fine (per-destination nonce tracking); `requiredGasLimit=200_000`; pre-signed tx
not underpriced on our fee config; `burnedFeesReportingRewardPercentage=0` valid.

**Watch during build (not blockers):** start the relayer only after both nodes' WS servers are up
(10s subscribe timeout); confirm relayer logs show connected-stake ≥ quorum on **both** signing
subnets before registering; if the universal Teleporter address is empty after publish, stop (the
`cast code` guard catches it).

## Source pointers
ICTT: `…/ictt/TokenHome/{ERC20TokenHome,TokenHome,ERC20TokenHomeUpgradeable}.sol`,
`…/ictt/TokenRemote/{NativeTokenRemote,NativeTokenRemoteUpgradeable,TokenRemote}.sol`,
`…/utilities/TokenScalingUtils.sol`, `…/mocks/ExampleERC20.sol`. Teleporter:
`…/teleporter/registry/{TeleporterRegistry,TeleporterRegistryAppUpgradeable}.sol`,
`…/utils/deployment-utils/deployment_utils.go`, `…/tests/utils/UniversalTeleporter*.txt`. Relayer:
`…/relayer/config/{config,source_blockchain,destination_blockchain}.go`,
`…/relayer/application_relayer.go`, `…/messages/teleporter/config.go`. Phase-3 fwd:
`…/validator-manager/NativeTokenStakingManager.sol:112-114`. Network/local:
`avalanchego/tests/fixture/tmpnet/genesis.go`, `phase1/genesis.json` (alloc `1e26`, `minBaseFee`
1 gwei, gasLimit 20M), `run/env.sh`.
