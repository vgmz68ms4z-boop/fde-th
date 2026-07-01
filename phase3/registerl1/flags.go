package main

import (
	"crypto/ecdsa"
	"encoding/hex"
	"flag"
	"log"
	"math/big"

	"github.com/ava-labs/avalanchego/ids"
	"github.com/ava-labs/avalanchego/utils/crypto/bls"
	"github.com/ava-labs/libevm/common"
	"github.com/ava-labs/libevm/crypto"
)

// config is the fully-parsed, validated tool input shared by both legs.
type config struct {
	mode      string // initiate | complete
	statePath string

	l1RPC      string
	pChainRPC  string
	evmChainID int64
	networkID  uint32

	key        *ecdsa.PrivateKey
	stakerAddr common.Address

	stakingMgr      common.Address
	vmAddr          common.Address
	rewardRecipient common.Address

	nodeID    ids.NodeID
	blsPub    [bls.PublicKeyLen]byte
	subnetID  ids.ID
	pChainBID ids.ID

	value             *big.Int
	delegationFeeBips uint16
	minStakeDuration  uint64

	aggURL           string
	ackMode          string // primary | subnet
	primaryNetworkID string
}

func parseFlags() *config {
	var (
		mode      = flag.String("mode", "initiate", "initiate (leg A) | complete (leg B)")
		statePath = flag.String("state", "run/phase3-state.json", "checkpoint file path")

		l1RPC      = flag.String("l1-rpc", "", "L1 EVM RPC URL")
		pChainRPC  = flag.String("pchain-rpc", "", "local P-Chain node URI (for the platform-cli hint)")
		evmChainID = flag.Int64("evm-chain-id", 99001, "L1 EVM chain id")
		networkID  = flag.Uint("network-id", 88888, "Avalanche network id")

		key   = flag.String("key", "", "staker private key hex (0x...); pays gas + stake")
		stake = flag.String("staking-manager", "", "NativeTokenStakingManager address")
		vm    = flag.String("vm", "", "ValidatorManager address (for the ACP99 event)")
		rcpt  = flag.String("reward-recipient", "", "reward recipient (default: staker address)")

		nodeID    = flag.String("node-id", "", "node1 NodeID")
		blsPub    = flag.String("bls-pub", "", "node1 BLS public key hex (0x...)")
		subnetID  = flag.String("subnet-id", "", "L1 subnet ID (cb58)")
		pChainBID = flag.String("pchain-blockchain-id", "11111111111111111111111111111111LpoYY", "P-Chain blockchain ID (cb58); source of the ack")

		value    = flag.String("value", "100000000000000000000", "stake in wei (msg.value); default 100e18")
		feeBips  = flag.Uint("delegation-fee-bips", 100, "delegationFeeBips")
		duration = flag.Uint64("min-stake-duration", 3600, "minStakeDuration seconds")

		aggURL    = flag.String("agg-url", "http://127.0.0.1:8090/aggregate-signatures", "signature-aggregator endpoint (live route)")
		ackMode   = flag.String("ack-mode", "subnet", "leg-B ack signer: subnet (L1 set — correct: warp verifies P-Chain-sourced msgs against the L1 subnet, config.go:234) | primary (fallback)")
		primaryID = flag.String("primary-network-id", "11111111111111111111111111111111LpoYY", "primary network subnet id (cb58)")
	)
	flag.Parse()

	c := &config{
		mode: *mode, statePath: *statePath,
		l1RPC: *l1RPC, pChainRPC: *pChainRPC, evmChainID: *evmChainID, networkID: uint32(*networkID),
		aggURL: *aggURL, ackMode: *ackMode, primaryNetworkID: *primaryID,
		delegationFeeBips: uint16(*feeBips), minStakeDuration: *duration,
	}

	req("l1-rpc", *l1RPC)
	req("key", *key)
	req("staking-manager", *stake)
	req("vm", *vm)
	req("node-id", *nodeID)
	req("subnet-id", *subnetID)

	k, err := crypto.HexToECDSA(trim0x(*key))
	fatal(err, "parse key")
	c.key = k
	c.stakerAddr = crypto.PubkeyToAddress(k.PublicKey)

	c.stakingMgr = common.HexToAddress(*stake)
	c.vmAddr = common.HexToAddress(*vm)
	if *rcpt != "" {
		c.rewardRecipient = common.HexToAddress(*rcpt)
	} else {
		c.rewardRecipient = c.stakerAddr
	}

	c.nodeID, err = ids.NodeIDFromString(*nodeID)
	fatal(err, "parse node-id")
	c.subnetID, err = ids.FromString(*subnetID)
	fatal(err, "parse subnet-id")
	c.pChainBID, err = ids.FromString(*pChainBID)
	fatal(err, "parse pchain-blockchain-id")

	// bls-pub is only needed by leg A (initiate); leg B (complete) reads it from the checkpoint.
	if *mode == "initiate" || *blsPub != "" {
		pkBytes, err := hex.DecodeString(trim0x(*blsPub))
		fatal(err, "decode bls-pub")
		if len(pkBytes) != bls.PublicKeyLen {
			log.Fatalf("bls-pub must be %d bytes, got %d", bls.PublicKeyLen, len(pkBytes))
		}
		copy(c.blsPub[:], pkBytes)
	}

	v, ok := new(big.Int).SetString(*value, 10)
	if !ok {
		log.Fatalf("invalid -value %q (want base-10 wei)", *value)
	}
	c.value = v
	return c
}

func req(name, v string) {
	if v == "" {
		log.Fatalf("-%s is required", name)
	}
}

func fatal(err error, ctx string) {
	if err != nil {
		log.Fatalf("%s: %v", ctx, err)
	}
}
