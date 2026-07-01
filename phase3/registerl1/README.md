# registerl1 — Phase-3 validator-registration warp round trip (VERIFIED)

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

## Status: VERIFIED end-to-end
Both on-chain Warp legs ran against the live L1 and node1 is Active in both P-Chain state and the
ValidatorManager (`phase3/verify.sh` gate passed; node1 validationID persisted to `run/env.sh`).
Also unit-tested (no network): checkpoint round-trip, `valueToWeight`, the ack and RegisterL1Validator
message construction (parsed back via the real warp types), and the aggregator request encoding.
Reused from `phase1/initl1`: predicate delivery, `waitMined`, the aggregator HTTP client, and tx/key
boilerplate (the warp-message construction for both legs is net-new — see `docs/PHASE3.md`).

### Resolved — leg-B ack signer (`-ack-mode = subnet`)
Who signs the `registered=true` ack was the one open question. **Answer: `subnet`** — the shipped
default (`flags.go`, `register-validator.sh`). A message whose source is the P-Chain is verified
against the *receiving L1's own* subnet set, never the primary network
(`subnet-evm/precompile/contracts/warp/config.go:234`, independent of `requirePrimaryNetworkSigners`),
so node0 alone (100 of 120 ≥ 67%) signs both legs. `-ack-mode primary` is retained only as a
fallback. Detail: `docs/PHASE3.md`, `docs/GOTCHAS.md` G16.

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
