// Command registerl1 drives the Phase-3 validator-registration warp round trip for
// node1, in two legs around the P-Chain RegisterL1ValidatorTx (which is issued out of
// band by `platform-cli l1 register-validator`):
//
//	leg A (-mode initiate): StakingManager.initiateValidatorRegistration{value} ->
//	  read validationID/expiry/weight from the ACP99Manager event -> extract the
//	  unsigned RegisterL1Validator warp message from the SendWarpMessage log ->
//	  aggregate with the L1 SUBNET -> print the signed message for platform-cli.
//
//	  >>> run `platform-cli l1 register-validator --message <printed> ...` here <<<
//
//	leg B (-mode complete): construct L1ValidatorRegistration(validationID, registered=true)
//	  with source = P-Chain blockchainID -> aggregate -> deliver to
//	  StakingManager.completeValidatorRegistration via the warp predicate tx.
//
// State is checkpointed to -state (default run/phase3-state.json) so the legs can run in
// separate invocations and resume after a failure within the 1-day registrationExpiry.
//
// STATUS: VERIFIED end-to-end. Both on-chain Warp legs ran against the live L1 and node1 is
// Active in both P-Chain state and the ValidatorManager (phase3/verify.sh gate passed). The
// leg-B ack signer is resolved: -ack-mode=subnet (P-Chain-sourced messages verify against the
// receiving L1's own subnet set — subnet-evm .../warp/config.go:234). See docs/PHASE3.md.
//
// Build (mirrors phase1/initl1 — drop into the pinned icm-services module copy):
//
//	cp main.go ~/work/icm-services/cmd/registerl1/main.go && \
//	  cd ~/work/icm-services && go build -buildvcs=false -o ~/work/run/registerl1 ./cmd/registerl1
package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math/big"
	"net/http"
	"os"
	"time"

	"github.com/ava-labs/avalanchego/graft/subnet-evm/precompile/contracts/warp"
	"github.com/ava-labs/avalanchego/ids"
	platformpb "github.com/ava-labs/avalanchego/proto/pb/platformvm"
	"github.com/ava-labs/avalanchego/utils/crypto/bls"
	"github.com/ava-labs/avalanchego/vms/evm/predicate"
	avalancheWarp "github.com/ava-labs/avalanchego/vms/platformvm/warp"
	warpMessage "github.com/ava-labs/avalanchego/vms/platformvm/warp/message"
	warpPayload "github.com/ava-labs/avalanchego/vms/platformvm/warp/payload"
	acp99 "github.com/ava-labs/icm-services/abi-bindings/go/validator-manager/ACP99Manager"
	stakingbind "github.com/ava-labs/icm-services/abi-bindings/go/validator-manager/NativeTokenStakingManager"
	"github.com/ava-labs/libevm/common"
	"github.com/ava-labs/libevm/core/types"
	"github.com/ava-labs/libevm/crypto"
	"github.com/ava-labs/libevm/ethclient"
	"google.golang.org/protobuf/proto"
)

func must(err error, ctx string) {
	if err != nil {
		log.Fatalf("%s: %v", ctx, err)
	}
}

// Checkpoint is the resumable state shared between the two legs (persisted as JSON).
type Checkpoint struct {
	Stage              string `json:"stage"`              // "" -> "initiated" -> "completed"
	ValidationID       string `json:"validationID"`       // cb58
	RegistrationExpiry uint64 `json:"registrationExpiry"` // unix seconds (contract: +1 day)
	Weight             uint64 `json:"weight"`
	NodeID             string `json:"nodeID"`
	BLSPubHex          string `json:"blsPubHex"`
	SubnetID           string `json:"subnetID"`           // cb58
	PChainBlockchainID string `json:"pChainBlockchainID"` // cb58
	SignedRegisterMsg  string `json:"signedRegisterMsgHex"`
}

func loadCheckpoint(path string) (*Checkpoint, error) {
	b, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return &Checkpoint{}, nil
	}
	if err != nil {
		return nil, err
	}
	var c Checkpoint
	if err := json.Unmarshal(b, &c); err != nil {
		return nil, err
	}
	return &c, nil
}

func (c *Checkpoint) save(path string) error {
	b, err := json.MarshalIndent(c, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, append(b, '\n'), 0o644)
}

// ---- pure builders (unit-tested; no network) ----------------------------------------

// valueToWeight mirrors StakingManager.valueToWeight (floor division).
func valueToWeight(value, factor *big.Int) uint64 {
	if factor.Sign() == 0 {
		return 0
	}
	return new(big.Int).Div(value, factor).Uint64()
}

// buildL1ValidatorRegistrationUnsigned builds the leg-B ack: an L1ValidatorRegistration
// payload (registered) wrapped in an AddressedCall, in an UnsignedMessage whose SOURCE
// chain is the P-Chain blockchainID (the message asserts P-Chain registration state).
func buildL1ValidatorRegistrationUnsigned(
	validationID ids.ID, registered bool, networkID uint32, pChainBlockchainID ids.ID,
) (*avalancheWarp.UnsignedMessage, error) {
	payload, err := warpMessage.NewL1ValidatorRegistration(validationID, registered)
	if err != nil {
		return nil, fmt.Errorf("NewL1ValidatorRegistration: %w", err)
	}
	ac, err := warpPayload.NewAddressedCall(nil, payload.Bytes())
	if err != nil {
		return nil, fmt.Errorf("NewAddressedCall: %w", err)
	}
	return avalancheWarp.NewUnsignedMessage(networkID, pChainBlockchainID, ac.Bytes())
}

// buildRegisterL1ValidatorMessage rebuilds the leg-A RegisterL1Validator message. In leg B
// its bytes are the justification preimage when -ack-mode=subnet (see runComplete).
func buildRegisterL1ValidatorMessage(
	subnetID ids.ID, nodeID ids.NodeID, blsPub [bls.PublicKeyLen]byte, expiry, weight uint64,
) ([]byte, error) {
	msg, err := warpMessage.NewRegisterL1Validator(
		subnetID, nodeID, blsPub, expiry,
		warpMessage.PChainOwner{}, warpMessage.PChainOwner{}, weight,
	)
	if err != nil {
		return nil, err
	}
	return msg.Bytes(), nil
}

// subnetJustification wraps a RegisterL1Validator message as the protobuf justification the
// aggregator needs when the L1 SUBNET self-attests registration (the -ack-mode=subnet path).
func subnetJustification(registerMsgBytes []byte) ([]byte, error) {
	return proto.Marshal(&platformpb.L1ValidatorRegistrationJustification{
		Preimage: &platformpb.L1ValidatorRegistrationJustification_RegisterL1ValidatorMessage{
			RegisterL1ValidatorMessage: registerMsgBytes,
		},
	})
}

// aggBody is the signature-aggregator request payload (factored out for testing).
func aggBody(unsigned, justification []byte, signingSubnet string, quorum uint64) []byte {
	b, _ := json.Marshal(map[string]any{
		"message":           hex.EncodeToString(unsigned),
		"justification":     hex.EncodeToString(justification),
		"signing-subnet-id": signingSubnet,
		"quorum-percentage": quorum,
		"p-chain-height":    0,
	})
	return b
}

// ---- network helpers (reused/adapted from phase1/initl1) -----------------------------

func aggregate(url string, unsigned, justification []byte, signingSubnet string, quorum uint64) ([]byte, error) {
	reqBody := aggBody(unsigned, justification, signingSubnet, quorum)
	var lastErr error
	for i := 0; i < 10; i++ {
		resp, err := http.Post(url, "application/json", bytes.NewReader(reqBody))
		if err != nil {
			lastErr = err
			time.Sleep(2 * time.Second)
			continue
		}
		body, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		if resp.StatusCode != http.StatusOK {
			lastErr = fmt.Errorf("aggregator status %d: %s", resp.StatusCode, string(body))
			time.Sleep(2 * time.Second)
			continue
		}
		var out struct {
			SignedMessage string `json:"signed-message"`
		}
		if err := json.Unmarshal(body, &out); err != nil {
			return nil, fmt.Errorf("decode agg response: %w", err)
		}
		return hex.DecodeString(out.SignedMessage)
	}
	return nil, fmt.Errorf("aggregate failed: %w", lastErr)
}

func waitMined(ctx context.Context, c *ethclient.Client, h common.Hash, label string) {
	for i := 0; i < 90; i++ {
		if r, err := c.TransactionReceipt(ctx, h); err == nil {
			if r.Status != 1 {
				log.Fatalf("%s tx reverted (%s)", label, h)
			}
			log.Printf("%s mined in block %d (tx %s)", label, r.BlockNumber, h)
			return
		}
		time.Sleep(time.Second)
	}
	log.Fatalf("%s: tx %s not mined in time", label, h)
}

// extractUnsignedWarp pulls the unsigned warp message emitted by the warp precompile in
// the given tx (the RegisterL1Validator message for leg A). Mirrors tests/utils chain.go.
func extractUnsignedWarp(r *types.Receipt) (*avalancheWarp.UnsignedMessage, error) {
	for _, lg := range r.Logs {
		if lg.Address == warp.ContractAddress {
			return warp.UnpackSendWarpEventDataToMessage(lg.Data)
		}
	}
	return nil, errors.New("no SendWarpMessage log from the warp precompile in tx")
}

// deliverPredicate sends a tx carrying `signed` in the warp predicate access list and
// `callData` to `to`. Reused verbatim-in-spirit from initl1's initializeValidatorSet leg.
func deliverPredicate(ctx context.Context, c *ethclient.Client, k *ecdsa.PrivateKey, chainID *big.Int, to common.Address, callData, signed []byte, label string) {
	from := crypto.PubkeyToAddress(k.PublicKey)
	nonce, err := c.PendingNonceAt(ctx, from)
	must(err, "nonce")
	head, err := c.HeaderByNumber(ctx, nil)
	must(err, "header")
	tip := big.NewInt(1_000_000_000)
	feeCap := new(big.Int).Add(new(big.Int).Mul(head.BaseFee, big.NewInt(2)), tip)
	tx := types.NewTx(&types.DynamicFeeTx{
		ChainID: chainID, Nonce: nonce, To: &to, Gas: 2_000_000,
		GasFeeCap: feeCap, GasTipCap: tip, Data: callData,
		AccessList: types.AccessList{{Address: warp.ContractAddress, StorageKeys: predicate.New(signed)}},
	})
	signedTx, err := types.SignTx(tx, types.LatestSignerForChainID(chainID), k)
	must(err, "sign "+label)
	must(c.SendTransaction(ctx, signedTx), "send "+label)
	waitMined(ctx, c, signedTx.Hash(), label)
}

// ---- legs -----------------------------------------------------------------------------

func runInitiate(ctx context.Context, cfg *config, ck *Checkpoint) {
	if ck.Stage == "initiated" || ck.Stage == "completed" {
		log.Printf("leg A already done (stage=%s, validationID=%s) — skipping initiate", ck.Stage, ck.ValidationID)
		printPlatformCLI(cfg, ck)
		return
	}
	client, err := ethclient.Dial(cfg.l1RPC)
	must(err, "dial l1")
	chainID := big.NewInt(cfg.evmChainID)

	stakingABI, err := stakingbind.NativeTokenStakingManagerMetaData.GetAbi()
	must(err, "staking abi")
	rewardRecipient := cfg.rewardRecipient
	owner := stakingbind.PChainOwner{Threshold: 1, Addresses: []common.Address{cfg.stakerAddr}}
	data, err := stakingABI.Pack("initiateValidatorRegistration",
		cfg.nodeID.Bytes(), cfg.blsPub[:], owner, owner,
		cfg.delegationFeeBips, cfg.minStakeDuration, rewardRecipient)
	must(err, "pack initiateValidatorRegistration")

	// Send the payable initiate tx (value = stake).
	from := crypto.PubkeyToAddress(cfg.key.PublicKey)
	nonce, err := client.PendingNonceAt(ctx, from)
	must(err, "nonce")
	head, err := client.HeaderByNumber(ctx, nil)
	must(err, "header")
	tip := big.NewInt(1_000_000_000)
	feeCap := new(big.Int).Add(new(big.Int).Mul(head.BaseFee, big.NewInt(2)), tip)
	to := cfg.stakingMgr
	tx := types.NewTx(&types.DynamicFeeTx{
		ChainID: chainID, Nonce: nonce, To: &to, Gas: 2_000_000,
		GasFeeCap: feeCap, GasTipCap: tip, Value: cfg.value, Data: data,
	})
	signedTx, err := types.SignTx(tx, types.LatestSignerForChainID(chainID), cfg.key)
	must(err, "sign initiate")
	must(client.SendTransaction(ctx, signedTx), "send initiate")
	waitMined(ctx, client, signedTx.Hash(), "initiateValidatorRegistration")
	receipt, err := client.TransactionReceipt(ctx, signedTx.Hash())
	must(err, "receipt")

	// validationID / expiry / weight from the ACP99Manager event.
	mgr, err := acp99.NewACP99Manager(cfg.vmAddr, client)
	must(err, "bind acp99")
	var ev *acp99.ACP99ManagerInitiatedValidatorRegistration
	for _, lg := range receipt.Logs {
		if e, perr := mgr.ParseInitiatedValidatorRegistration(*lg); perr == nil {
			ev = e
			break
		}
	}
	if ev == nil {
		log.Fatalf("InitiatedValidatorRegistration event not found in tx logs")
	}
	validationID := ids.ID(ev.ValidationID)
	log.Printf("validationID=%s expiry=%d weight=%d", validationID, ev.RegistrationExpiry, ev.Weight)

	// Unsigned RegisterL1Validator message from the warp precompile log -> sign with the L1 subnet.
	unsigned, err := extractUnsignedWarp(receipt)
	must(err, "extract unsigned RegisterL1Validator")
	signed, err := aggregate(cfg.aggURL, unsigned.Bytes(), nil, cfg.subnetID.String(), 67)
	must(err, "aggregate RegisterL1Validator (subnet)")
	log.Printf("signed RegisterL1Validator message (%d bytes)", len(signed))

	ck.Stage = "initiated"
	ck.ValidationID = validationID.String()
	ck.RegistrationExpiry = ev.RegistrationExpiry
	ck.Weight = ev.Weight
	ck.NodeID = cfg.nodeID.String()
	ck.BLSPubHex = "0x" + hex.EncodeToString(cfg.blsPub[:])
	ck.SubnetID = cfg.subnetID.String()
	ck.PChainBlockchainID = cfg.pChainBID.String()
	ck.SignedRegisterMsg = hex.EncodeToString(signed)
	must(ck.save(cfg.statePath), "save checkpoint")
	printPlatformCLI(cfg, ck)
}

func printPlatformCLI(cfg *config, ck *Checkpoint) {
	fmt.Printf("\nSIGNED_REGISTER_MESSAGE=%s\n", ck.SignedRegisterMsg)
	fmt.Printf("\n# NEXT (leg A.5): register on the P-Chain, then run -mode complete:\n")
	fmt.Printf("#   platform-cli l1 register-validator --message %s \\\n", ck.SignedRegisterMsg)
	fmt.Printf("#     --pop <node1-PoP-hex> --balance 1 --rpc-url %s --key-name ewoq --allow-insecure-http\n", cfg.pChainRPC)
}

func runComplete(ctx context.Context, cfg *config, ck *Checkpoint) {
	if ck.Stage != "initiated" {
		log.Fatalf("cannot complete: checkpoint stage is %q (run -mode initiate first)", ck.Stage)
	}
	validationID, err := ids.FromString(ck.ValidationID)
	must(err, "parse validationID")
	pChainBID, err := ids.FromString(ck.PChainBlockchainID)
	must(err, "parse pChainBlockchainID")

	// Build the registered=true ack (source chain = P-Chain blockchainID).
	unsigned, err := buildL1ValidatorRegistrationUnsigned(validationID, true, cfg.networkID, pChainBID)
	must(err, "build L1ValidatorRegistration")

	// ack signer selection — RESOLVED: the running L1 accepts `subnet` (default). A P-Chain-sourced
	// message is verified against the receiving L1's own subnet set (warp/config.go:234), so node0
	// alone signs. `primary` is retained only as a fallback.
	//   primary: the P-Chain (after RegisterL1ValidatorTx) signs natively; justification nil;
	//            aggregate against the PRIMARY network (needs both nodes for 67%).
	//   subnet:  the L1 subnet self-attests; justification = RegisterL1Validator preimage;
	//            aggregate against the L1 SUBNET (the tests/utils path, validator_manager.go:1488).
	var justification []byte
	var signingSubnet string
	switch cfg.ackMode {
	case "primary":
		justification = nil
		signingSubnet = cfg.primaryNetworkID // 11111111111111111111111111111111LpoYY
	case "subnet":
		subnetID, e := ids.FromString(ck.SubnetID)
		must(e, "parse subnetID")
		nodeID, e := ids.NodeIDFromString(ck.NodeID)
		must(e, "parse nodeID")
		blsPub := decodeBLS(ck.BLSPubHex)
		reg, e := buildRegisterL1ValidatorMessage(subnetID, nodeID, blsPub, ck.RegistrationExpiry, ck.Weight)
		must(e, "rebuild RegisterL1Validator")
		justification, e = subnetJustification(reg)
		must(e, "marshal justification")
		signingSubnet = subnetID.String()
	default:
		log.Fatalf("unknown -ack-mode %q (want primary|subnet)", cfg.ackMode)
	}

	signed, err := aggregate(cfg.aggURL, unsigned.Bytes(), justification, signingSubnet, 67)
	must(err, "aggregate L1ValidatorRegistration ack")

	// Deliver to completeValidatorRegistration(messageIndex=0) via the warp predicate.
	stakingABI, err := stakingbind.NativeTokenStakingManagerMetaData.GetAbi()
	must(err, "staking abi")
	callData, err := stakingABI.Pack("completeValidatorRegistration", uint32(0))
	must(err, "pack completeValidatorRegistration")
	client, err := ethclient.Dial(cfg.l1RPC)
	must(err, "dial l1")
	deliverPredicate(ctx, client, cfg.key, big.NewInt(cfg.evmChainID), cfg.stakingMgr, callData, signed, "completeValidatorRegistration")

	ck.Stage = "completed"
	must(ck.save(cfg.statePath), "save checkpoint")
	log.Printf("SUCCESS: node1 registration completed (validationID=%s)", ck.ValidationID)
}

func decodeBLS(h string) [bls.PublicKeyLen]byte {
	var out [bls.PublicKeyLen]byte
	b, err := hex.DecodeString(trim0x(h))
	must(err, "decode bls pub")
	copy(out[:], b)
	return out
}

func trim0x(s string) string {
	if len(s) >= 2 && s[:2] == "0x" {
		return s[2:]
	}
	return s
}

func main() {
	cfg := parseFlags()
	ctx := context.Background()
	ck, err := loadCheckpoint(cfg.statePath)
	must(err, "load checkpoint")

	switch cfg.mode {
	case "initiate":
		runInitiate(ctx, cfg, ck)
	case "complete":
		runComplete(ctx, cfg, ck)
	default:
		log.Fatalf("unknown -mode %q (want initiate|complete)", cfg.mode)
	}
}
