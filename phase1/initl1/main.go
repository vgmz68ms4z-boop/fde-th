// Command initl1 finishes Phase 1: it initializes the ValidatorManager and then
// initializes the on-chain validator set from the P-Chain SubnetToL1Conversion, using
// the signature-aggregator HTTP API to obtain the signed Warp message and delivering it
// via the Warp tx predicate (mirrors icm-contracts tests/utils InitializeValidatorSet).
package main

import (
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"math/big"
	"net/http"
	"time"

	"github.com/ava-labs/avalanchego/graft/subnet-evm/precompile/contracts/warp"
	"github.com/ava-labs/avalanchego/ids"
	"github.com/ava-labs/avalanchego/utils/crypto/bls"
	"github.com/ava-labs/avalanchego/vms/evm/predicate"
	avalancheWarp "github.com/ava-labs/avalanchego/vms/platformvm/warp"
	warpMessage "github.com/ava-labs/avalanchego/vms/platformvm/warp/message"
	warpPayload "github.com/ava-labs/avalanchego/vms/platformvm/warp/payload"
	acp99 "github.com/ava-labs/icm-services/abi-bindings/go/validator-manager/ACP99Manager"
	vmbind "github.com/ava-labs/icm-services/abi-bindings/go/validator-manager/ValidatorManager"
	"github.com/ava-labs/libevm/accounts/abi/bind"
	"github.com/ava-labs/libevm/common"
	"github.com/ava-labs/libevm/core/types"
	"github.com/ava-labs/libevm/crypto"
	"github.com/ava-labs/libevm/ethclient"
)

func must(err error, ctx string) {
	if err != nil {
		log.Fatalf("%s: %v", ctx, err)
	}
}

func main() {
	var (
		l1RPC      = flag.String("l1-rpc", "", "L1 EVM RPC URL")
		evmChainID = flag.Int64("evm-chain-id", 99001, "L1 EVM chain id")
		pk         = flag.String("key", "", "deployer private key hex (0x...)")
		vmAddr     = flag.String("vm", "", "ValidatorManager address")
		adminAddr  = flag.String("admin", "", "admin = PoAManager address")
		subnetID   = flag.String("subnet-id", "", "subnet ID (cb58)")
		blockchain = flag.String("blockchain-id", "", "L1 blockchain ID (cb58) = manager chain")
		networkID  = flag.Uint("network-id", 88888, "network id")
		nodeID     = flag.String("node-id", "", "validator NodeID")
		blsPub     = flag.String("bls-pub", "", "validator BLS public key hex (0x...)")
		weight     = flag.Uint64("weight", 100, "validator weight")
		aggURL     = flag.String("agg-url", "http://127.0.0.1:8090/v1/signatureAggregator/aggregateSignatures", "signature aggregator aggregate endpoint")
		doInit     = flag.Bool("do-initialize", true, "call ValidatorManager.initialize first")
	)
	flag.Parse()

	ctx := context.Background()
	key, err := crypto.HexToECDSA((*pk)[2:])
	must(err, "parse key")
	chainID := big.NewInt(*evmChainID)

	client, err := ethclient.Dial(*l1RPC)
	must(err, "dial l1")
	vmAddress := common.HexToAddress(*vmAddr)

	sID, err := ids.FromString(*subnetID)
	must(err, "parse subnetID")
	bID, err := ids.FromString(*blockchain)
	must(err, "parse blockchainID")
	nID, err := ids.NodeIDFromString(*nodeID)
	must(err, "parse nodeID")

	// ---- 1. initialize(ValidatorManagerSettings) ----
	if *doInit {
		vm, err := vmbind.NewValidatorManager(vmAddress, client)
		must(err, "bind ValidatorManager")
		auth, err := bind.NewKeyedTransactorWithChainID(key, chainID)
		must(err, "transactor")
		tx, err := vm.Initialize(auth, vmbind.ValidatorManagerSettings{
			Admin:                  common.HexToAddress(*adminAddr),
			SubnetID:               sID,
			ChurnPeriodSeconds:     0,
			MaximumChurnPercentage: 20,
		})
		must(err, "initialize")
		waitMined(ctx, client, tx.Hash(), "initialize")
	}

	// ---- 2. build SubnetToL1Conversion data + unsigned warp message ----
	var blsPK [bls.PublicKeyLen]byte
	pkBytes, err := hex.DecodeString((*blsPub)[2:])
	must(err, "decode bls pub")
	copy(blsPK[:], pkBytes)

	convData := warpMessage.SubnetToL1ConversionData{
		SubnetID:       sID,
		ManagerChainID: bID,
		ManagerAddress: vmAddress[:],
		Validators: []warpMessage.SubnetToL1ConversionValidatorData{{
			NodeID:       nID.Bytes(),
			BLSPublicKey: blsPK,
			Weight:       *weight,
		}},
	}
	convID, err := warpMessage.SubnetToL1ConversionID(convData)
	must(err, "conversionID")
	log.Printf("conversionID = %s", convID)

	convPayload, err := warpMessage.NewSubnetToL1Conversion(convID)
	must(err, "NewSubnetToL1Conversion")
	addressedCall, err := warpPayload.NewAddressedCall(nil, convPayload.Bytes())
	must(err, "NewAddressedCall")
	// Warp source chain for SubnetToL1Conversion is the P-Chain (blockchainID = ids.Empty).
	unsigned, err := avalancheWarp.NewUnsignedMessage(uint32(*networkID), ids.Empty, addressedCall.Bytes())
	must(err, "NewUnsignedMessage")

	// ---- 3. aggregate signature via the signature-aggregator HTTP API ----
	signedBytes := aggregate(*aggURL, unsigned.Bytes(), sID[:], sID.String(), 67)
	signed, err := avalancheWarp.ParseMessage(signedBytes)
	must(err, "parse signed message")
	log.Printf("got signed warp message (%d bytes)", len(signed.Bytes()))

	// ---- 4. deliver initializeValidatorSet via Warp predicate tx ----
	abi, err := acp99.ACP99ManagerMetaData.GetAbi()
	must(err, "abi")
	convABI := acp99.ConversionData{
		SubnetID:                     sID,
		ValidatorManagerBlockchainID: bID,
		ValidatorManagerAddress:      vmAddress,
		InitialValidators: []acp99.InitialValidator{{
			NodeID:       nID.Bytes(),
			BlsPublicKey: blsPK[:],
			Weight:       *weight,
		}},
	}
	callData, err := abi.Pack("initializeValidatorSet", convABI, uint32(0))
	must(err, "pack initializeValidatorSet")

	from := crypto.PubkeyToAddress(key.PublicKey)
	nonce, err := client.PendingNonceAt(ctx, from)
	must(err, "nonce")
	head, err := client.HeaderByNumber(ctx, nil)
	must(err, "header")
	tip := big.NewInt(1_000_000_000)
	feeCap := new(big.Int).Add(new(big.Int).Mul(head.BaseFee, big.NewInt(2)), tip)

	tx := types.NewTx(&types.DynamicFeeTx{
		ChainID:   chainID,
		Nonce:     nonce,
		To:        &vmAddress,
		Gas:       2_000_000,
		GasFeeCap: feeCap,
		GasTipCap: tip,
		Data:      callData,
		AccessList: types.AccessList{{
			Address:     warp.ContractAddress,
			StorageKeys: predicate.New(signed.Bytes()),
		}},
	})
	signedTx, err := types.SignTx(tx, types.LatestSignerForChainID(chainID), key)
	must(err, "sign tx")
	must(client.SendTransaction(ctx, signedTx), "send initializeValidatorSet")
	waitMined(ctx, client, signedTx.Hash(), "initializeValidatorSet")

	// ---- 5. verify ----
	vmCaller, err := vmbind.NewValidatorManager(vmAddress, client)
	must(err, "bind verify")
	total, err := vmCaller.L1TotalWeight(&bind.CallOpts{Context: ctx})
	must(err, "l1TotalWeight")
	log.Printf("SUCCESS: ValidatorManager L1TotalWeight = %d", total)
}

func waitMined(ctx context.Context, c *ethclient.Client, h common.Hash, label string) {
	for i := 0; i < 60; i++ {
		r, err := c.TransactionReceipt(ctx, h)
		if err == nil {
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

func aggregate(url string, unsigned, justification []byte, signingSubnet string, quorum uint64) []byte {
	reqBody, _ := json.Marshal(map[string]any{
		"message":           hex.EncodeToString(unsigned),
		"justification":     hex.EncodeToString(justification),
		"signing-subnet-id": signingSubnet,
		"quorum-percentage": quorum,
		"p-chain-height":    0,
	})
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
		must(json.Unmarshal(body, &out), "decode agg response")
		b, err := hex.DecodeString(out.SignedMessage)
		must(err, "decode signed message hex")
		return b
	}
	log.Fatalf("aggregate failed: %v", lastErr)
	return nil
}
