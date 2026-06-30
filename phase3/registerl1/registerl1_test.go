package main

import (
	"encoding/json"
	"math/big"
	"path/filepath"
	"testing"

	"github.com/ava-labs/avalanchego/ids"
	"github.com/ava-labs/avalanchego/utils/crypto/bls"
	avalancheWarp "github.com/ava-labs/avalanchego/vms/platformvm/warp"
	warpMessage "github.com/ava-labs/avalanchego/vms/platformvm/warp/message"
	warpPayload "github.com/ava-labs/avalanchego/vms/platformvm/warp/payload"
)

// e18 returns n * 1e18 as a big.Int.
func e18(n int64) *big.Int {
	return new(big.Int).Mul(big.NewInt(n), new(big.Int).Exp(big.NewInt(10), big.NewInt(18), nil))
}

func TestValueToWeight(t *testing.T) {
	factor := e18(5) // weightToValueFactor = 5e18
	cases := []struct {
		value *big.Int
		want  uint64
	}{
		{e18(100), 20}, // 100 native -> weight 20 (the churn-capped entry)
		{e18(5), 1},    // minimum stake -> weight 1
		{e18(500), 100},
		{big.NewInt(0), 0},
	}
	for _, c := range cases {
		if got := valueToWeight(c.value, factor); got != c.want {
			t.Errorf("valueToWeight(%s) = %d, want %d", c.value, got, c.want)
		}
	}
	if got := valueToWeight(e18(100), big.NewInt(0)); got != 0 {
		t.Errorf("valueToWeight with zero factor = %d, want 0 (guard)", got)
	}
}

func TestCheckpointRoundTrip(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "state.json")

	// missing file -> empty checkpoint, no error
	c0, err := loadCheckpoint(path)
	if err != nil {
		t.Fatalf("loadCheckpoint(missing): %v", err)
	}
	if c0.Stage != "" {
		t.Fatalf("missing checkpoint should be empty, got stage %q", c0.Stage)
	}

	want := &Checkpoint{
		Stage:              "initiated",
		ValidationID:       ids.GenerateTestID().String(),
		RegistrationExpiry: 1893456000,
		Weight:             20,
		NodeID:             "NodeID-DVhC5vB6WaoZMMrNowVipUiTGPFnujsca",
		BLSPubHex:          "0xabcd",
		SubnetID:           ids.GenerateTestID().String(),
		PChainBlockchainID: "11111111111111111111111111111111LpoYY",
		SignedRegisterMsg:  "deadbeef",
	}
	if err := want.save(path); err != nil {
		t.Fatalf("save: %v", err)
	}
	got, err := loadCheckpoint(path)
	if err != nil {
		t.Fatalf("loadCheckpoint: %v", err)
	}
	if *got != *want {
		t.Errorf("round trip mismatch:\n got %+v\nwant %+v", *got, *want)
	}
}

// TestBuildAckRoundTrips proves the leg-B ack is well-formed: source chain = P-Chain,
// and the inner payload parses back to the same validationID + registered flag.
func TestBuildAckRoundTrips(t *testing.T) {
	validationID := ids.GenerateTestID()
	pChainBID := ids.GenerateTestID()
	const networkID uint32 = 88888

	unsigned, err := buildL1ValidatorRegistrationUnsigned(validationID, true, networkID, pChainBID)
	if err != nil {
		t.Fatalf("build ack: %v", err)
	}
	if unsigned.NetworkID != networkID {
		t.Errorf("networkID = %d, want %d", unsigned.NetworkID, networkID)
	}
	if unsigned.SourceChainID != pChainBID {
		t.Errorf("sourceChainID = %s, want P-Chain %s", unsigned.SourceChainID, pChainBID)
	}

	// Re-parse the whole unsigned message, then the AddressedCall, then the payload.
	reparsed, err := avalancheWarp.ParseUnsignedMessage(unsigned.Bytes())
	if err != nil {
		t.Fatalf("ParseUnsignedMessage: %v", err)
	}
	ac, err := warpPayload.ParseAddressedCall(reparsed.Payload)
	if err != nil {
		t.Fatalf("ParseAddressedCall: %v", err)
	}
	reg, err := warpMessage.ParseL1ValidatorRegistration(ac.Payload)
	if err != nil {
		t.Fatalf("ParseL1ValidatorRegistration: %v", err)
	}
	if reg.ValidationID != validationID {
		t.Errorf("validationID = %s, want %s", reg.ValidationID, validationID)
	}
	if !reg.Registered {
		t.Errorf("registered = false, want true")
	}
}

// TestBuildRegisterMessageRoundTrips proves the justification preimage (leg-B subnet mode)
// is a valid RegisterL1Validator message carrying the right subnet/weight.
func TestBuildRegisterMessageRoundTrips(t *testing.T) {
	subnetID := ids.GenerateTestID()
	nodeID := ids.GenerateTestNodeID()
	var blsPub [bls.PublicKeyLen]byte
	blsPub[0], blsPub[bls.PublicKeyLen-1] = 0x11, 0x22
	const expiry, weight uint64 = 1893456000, 20

	raw, err := buildRegisterL1ValidatorMessage(subnetID, nodeID, blsPub, expiry, weight)
	if err != nil {
		t.Fatalf("build RegisterL1Validator: %v", err)
	}
	parsed, err := warpMessage.ParseRegisterL1Validator(raw)
	if err != nil {
		t.Fatalf("ParseRegisterL1Validator: %v", err)
	}
	if parsed.SubnetID != subnetID {
		t.Errorf("subnetID = %s, want %s", parsed.SubnetID, subnetID)
	}
	if parsed.Weight != weight {
		t.Errorf("weight = %d, want %d", parsed.Weight, weight)
	}
	if parsed.Expiry != expiry {
		t.Errorf("expiry = %d, want %d", parsed.Expiry, expiry)
	}
}

// TestAggBodyShape locks the aggregator request encoding (hex fields + signing subnet).
func TestAggBodyShape(t *testing.T) {
	body := aggBody([]byte{0xde, 0xad}, []byte{0xbe, 0xef}, "subnet-xyz", 67)
	var m map[string]any
	if err := json.Unmarshal(body, &m); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if m["message"] != "dead" {
		t.Errorf("message = %v, want dead", m["message"])
	}
	if m["justification"] != "beef" {
		t.Errorf("justification = %v, want beef", m["justification"])
	}
	if m["signing-subnet-id"] != "subnet-xyz" {
		t.Errorf("signing-subnet-id = %v", m["signing-subnet-id"])
	}
	if m["quorum-percentage"].(float64) != 67 {
		t.Errorf("quorum-percentage = %v, want 67", m["quorum-percentage"])
	}
	// nil justification must encode as the empty string, not "null".
	if b := aggBody([]byte{0x01}, nil, "s", 67); func() bool {
		_ = json.Unmarshal(b, &m)
		return m["justification"] != ""
	}() {
		t.Errorf("nil justification should encode as empty string, got %v", m["justification"])
	}
}

func TestTrim0x(t *testing.T) {
	if trim0x("0xabc") != "abc" || trim0x("abc") != "abc" {
		t.Errorf("trim0x broken")
	}
}
