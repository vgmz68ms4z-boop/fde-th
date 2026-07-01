# DIAGRAMS.md — Visual reference

Birds-eye views of the running system, the deployed resources, and the Phase-3 PoA→PoS migration.
Diagrams are Mermaid (render on GitHub / most Markdown viewers). Addresses are abbreviated; the
authoritative values are in `run/env.sh` and `docs/KEYS.md`. Referenced from `WRITEUP.md`,
`docs/ARCHITECTURE.md`, and `docs/PHASE3.md`.

---

## 1. System topology (birds-eye)

One local `tmpnet` primary network of **two nodes**. **node0** is the only L1 validator (PoA and,
after Phase 3, the dominant PoS validator); **node1** joins the L1 validator set via staking in
Phase 3. Two chains matter to the build — the **C-Chain** (where the ERC-20 cash lives) and the
**L1** (chainId 99001, where cash becomes native gas/stake) — linked by the ICM off-chain services.

```mermaid
flowchart LR
  subgraph primary["tmpnet primary network (NetworkID 88888)"]
    n0["node0 — L1 validator (BLS signer)"]
    n1["node1 — bootstrap peer, then staked L1 validator"]
  end

  subgraph cchain["C-Chain (primary)"]
    cash["ExampleERC20 'cash' (1e28)"]
    home["ERC20TokenHome (locks cash)"]
    tregC["TeleporterRegistry + Messenger"]
  end

  subgraph l1["L1 subnet-EVM (chainId 99001)"]
    remote["NativeTokenRemote (mints native)"]
    minter["Native Minter precompile 0x…0201"]
    vm["ValidatorManager"]
    poa["PoAManager (Ownable)"]
    stk["NativeTokenStakingManager"]
    tregL["TeleporterRegistry + Messenger"]
  end

  subgraph offchain["ICM off-chain services (tmux)"]
    relayer["icm-relayer (delivers both ways)"]
    sigagg["signature-aggregator (Warp quorums)"]
  end

  pchain["P-Chain — subnet/L1 registry, validator set"]

  cash --- home
  home <-->|"Teleporter messages"| relayer
  relayer <-->|"Teleporter messages"| remote
  remote -->|"setEnabled → mintNativeCoin"| minter
  sigagg -->|"BLS signatures"| relayer
  n0 -. "signs Warp" .-> sigagg
  poa -->|owns| vm
  stk -.->|"owns after Phase 3 handoff"| vm
  vm <-->|"Warp: convert / register / ack"| pchain
  n0 & n1 --- pchain
```

---

## 2. Deployed resources & control chains

What is deployed where, who owns it, and how the one token plays three roles. The **admin/deployer**
key (`0x09489ada…`) owns everything on the L1; **ewoq** operates the P-Chain and holds the cash on the
C-Chain (see `docs/KEYS.md`).

```mermaid
flowchart TB
  subgraph C["C-Chain"]
    direction TB
    Cash["cash ERC-20  0x5aa0…c70e  (supply 1e28, held by ewoq)"]
    Home["ERC20TokenHome  0x5db9…43a9  (manager = ewoq)"]
    Cash --> Home
  end

  subgraph L["L1  (chainId 99001)"]
    direction TB
    Remote["NativeTokenRemote  0x7599…63c8"]
    Minter["Native Minter precompile  (admin = deployer)"]
    VM["ValidatorManager  0xe69f…af95"]
    PoA["PoAManager  0x0e9c…2820  (owner = deployer)"]
    Stk["NativeTokenStakingManager  0xc85A…3627"]
    Rew["ExampleRewardCalculator  0xf4b5…5fC6"]
    Remote -->|mints via| Minter
    PoA -->|owns| VM
    Stk -->|"owns (post-handoff)"| VM
    Stk --- Rew
  end

  Home <==>|"ICTT: lock ⇄ mint (relayer + sigagg)"| Remote

  role1["role 1: GAS — every L1 tx pays fees in bridged native"]
  role2["role 2: STAKE — staker stakes bridged native via StakingManager"]
  role3["role 3: SETTLEMENT — payer C-Chain cash → payee L1 native"]
  Remote -.-> role1
  Stk -.-> role2
  Home -.-> role3
```

**Control chains**
- **PoA (Phase 1):** `admin/deployer key → PoAManager → ValidatorManager`.
- **PoS (after Phase 3 handoff):** `NativeTokenStakingManager → ValidatorManager` (one-way; the
  admin→PoAManager path reverts thereafter).

---

## 3. Phase 3 — PoA → PoS migration (sequence)

The handoff moves control of the validator set from the admin key to the StakingManager, then a
second validator joins **through staking** (not the conversion tx) via a two-leg Warp round trip
with the P-Chain.

```mermaid
sequenceDiagram
    autonumber
    participant Admin as admin/deployer key
    participant PoA as PoAManager
    participant VM as ValidatorManager
    participant Stk as NativeTokenStakingManager
    participant Staker as staker EOA (node1)
    participant SA as signature-aggregator
    participant P as P-Chain

    Note over Admin,Stk: A. Deploy + handoff (irreversible)
    Admin->>Stk: deploy + initialize(VM, rewardCalc, weight=native)
    Admin->>PoA: transferValidatorManagerOwnership(Stk)
    PoA->>VM: transferOwnership(Stk)
    Note over VM: owner = StakingManager. admin→PoA path now reverts.

    Note over Staker: B. Fund by bridging cash → native (Phase-2 rails)
    Staker->>Staker: 110 cash bridged in, stake 100 native

    Note over Staker,P: C. Register round trip (Warp, both directions)
    Staker->>Stk: initiateValidatorRegistration (stake 100e18 as msg.value)
    Stk-->>SA: emit RegisterL1Validator (Warp msg)
    SA->>SA: aggregate BLS (L1 subnet set — node0 = 100/120 ≥ 67%)
    SA->>P: RegisterL1ValidatorTx  (submit via platform-cli, ewoq pays balance)
    P-->>SA: L1ValidatorRegistration(registered=true) ack (Warp)
    SA->>Stk: completeValidatorRegistration(ack via Warp predicate)
    Note over VM: node1 Active — weight 20 (churn-capped), l1TotalWeight = 120
```

**Result (validated live):** P-Chain `getCurrentValidators` = 2 (node0 = 100, node1 = 20);
`ValidatorManager.owner` = StakingManager; `l1TotalWeight` = 120; node1's StakingManager PoS-owner is
the funded staker (≠ 0) while node0's is 0 (PoA-origin) — proving node1 arrived via staking.
