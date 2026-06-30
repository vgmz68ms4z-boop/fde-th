# registerl1 — Phase-3 validator-registration warp round trip (STUB)

Drives node1's registration through the `NativeTokenStakingManager` in two legs around the
P-Chain `RegisterL1ValidatorTx` (issued out of band by `platform-cli l1 register-validator`).
State is checkpointed to `run/phase3-state.json` so the legs run as separate invocations and
resume after a failure within the 1-day `registrationExpiry`.

```
leg A  -mode initiate
  StakingManager.initiateValidatorRegistration{value:100e18}(...)
  -> read validationID/expiry/weight from the ACP99Manager event
  -> extract the unsigned RegisterL1Validator msg from the SendWarpMessage log
  -> aggregate with the L1 SUBNET (node0)  -> print signed message + checkpoint

  >>> platform-cli l1 register-validator --message <printed> --pop <node1 PoP> \
        --balance 1 --rpc-url $NODE_URI --key-name ewoq --allow-insecure-http   <<<

leg B  -mode complete
  build L1ValidatorRegistration(validationID, registered=true), source = P-Chain blockchainID
  -> aggregate (see -ack-mode) -> deliver to completeValidatorRegistration via warp predicate
```

## Status: STUB
Implemented + **unit-tested** (no network): checkpoint round-trip, `valueToWeight`, the ack and
RegisterL1Validator message construction (parsed back via the real warp types), and the
aggregator request encoding. The on-chain legs are wired against verified APIs but are
**UNVERIFIED end-to-end** — run them against the live L1 during the build and fill the
`TODO(build)` gaps. Reused from `phase1/initl1`: predicate delivery, `waitMined`, the aggregator
HTTP client, and tx/key boilerplate.

### Open item — leg-B ack signer (`-ack-mode`)
Who signs the `registered=true` ack is the one thing to confirm before relying on leg B:
- **`primary`** (default): the P-Chain signs natively after the `RegisterL1ValidatorTx`;
  justification nil; aggregate against the **primary network** (needs both nodes for 67%).
  This matches the production ACP-77 flow and the Phase-3 plan.
- **`subnet`**: the L1 subnet self-attests; justification = the RegisterL1Validator preimage
  (protobuf); aggregate against the **L1 subnet**. This is what the pinned tests/utils path does
  (`icm-contracts/tests/utils/validator_manager.go:1488` `ConstructL1ValidatorRegistrationMessage`).

Try `primary` first; if the aggregator/L1 rejects it, fall back to `subnet`. Log the outcome to
`docs/GOTCHAS.md`.

## Build
```
cp main.go flags.go ~/work/icm-services/cmd/registerl1/ && \
  cd ~/work/icm-services && go build -buildvcs=false -o ~/work/run/registerl1 ./cmd/registerl1
```

## Test
```
cp *.go ~/work/icm-services/cmd/registerl1/ && cd ~/work/icm-services && go test ./cmd/registerl1/
```

## Run (driven by `phase3/register-validator.sh`)
```
source ~/work/run/env.sh
run/registerl1 -mode initiate -l1-rpc "$L1_RPC" -key "$STAKER_PK" \
  -staking-manager "$STAKING_MANAGER" -vm "$VM_ADDR" \
  -node-id "$NODE1_ID" -bls-pub "$NODE1_BLS_PUB" -subnet-id "$SUBNET_ID" \
  -pchain-rpc "$NODE_URI" -value 100000000000000000000
# ... run the printed platform-cli command ...
run/registerl1 -mode complete -l1-rpc "$L1_RPC" -key "$STAKER_PK" \
  -staking-manager "$STAKING_MANAGER" -vm "$VM_ADDR" -node-id "$NODE1_ID" \
  -subnet-id "$SUBNET_ID" -ack-mode primary
```
