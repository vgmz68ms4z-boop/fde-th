// Command track-node1 makes a single tmpnet node (node1) start tracking the L1 subnet
// and restarts ONLY that node — node0 (the sole subnet signer for the L1->P initiate
// leg, and one of two primary signers for the P->L1 ack) is never touched.
//
// It uses the avalanchego tmpnet library directly (no `tmpnetctl restart-network`,
// which would bounce every node and re-randomize every dynamic port). With per-node
// ReuseDynamicPorts the node keeps its HTTP/RPC port across the restart, but the
// STAKING port is NOT preserved (the runtime only saves the API port — see
// process_runtime.go saveAPIPort), so the caller must refresh node1's staking address
// wherever it is pinned (run/env.sh NODE1_STAKE, the sig-aggregator + relayer peer
// lists). This tool prints the refreshed values on stdout for that purpose.
//
// Build (mirrors phase1/initl1 — drop into the pinned icm-services module copy):
//
//	cp main.go ~/work/icm-services/cmd/track-node1/main.go
//	cd ~/work/icm-services && go build -buildvcs=false -o ~/work/run/track-node1 ./cmd/track-node1
//
// Run:
//
//	run/track-node1 -network-dir ~/work/run/networks/latest \
//	  -node-id "$NODE1_ID" -subnet-id "$SUBNET_ID"
package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"os"
	"strings"
	"time"

	"github.com/ava-labs/avalanchego/config"
	"github.com/ava-labs/avalanchego/ids"
	"github.com/ava-labs/avalanchego/tests/fixture/tmpnet"
	"github.com/ava-labs/avalanchego/utils/logging"
)

func fatalf(format string, args ...any) {
	log.Printf("ERROR: "+format, args...)
	os.Exit(1)
}

// mergeSubnet appends subnetID to an existing comma-separated track-subnets value,
// preserving any subnets already tracked and avoiding duplicates.
func mergeSubnet(existing, subnetID string) string {
	existing = strings.TrimSpace(existing)
	if existing == "" {
		return subnetID
	}
	for _, s := range strings.Split(existing, ",") {
		if strings.TrimSpace(s) == subnetID {
			return existing // already tracked
		}
	}
	return existing + "," + subnetID
}

func main() {
	log.SetFlags(0)
	log.SetPrefix("[track-node1] ")

	networkDir := flag.String("network-dir", "", "path to the tmpnet network dir (e.g. ~/work/run/networks/latest)")
	nodeIDStr := flag.String("node-id", "", "NodeID of the node to add to the subnet and restart (node1)")
	subnetIDStr := flag.String("subnet-id", "", "SubnetID (cb58) for the node to track")
	healthTimeout := flag.Duration("health-timeout", 5*time.Minute, "max time to wait for the node to become healthy after restart")
	dryRun := flag.Bool("dry-run", false, "print the intended flag/runtime changes and exit without restarting")
	flag.Parse()

	switch {
	case *networkDir == "":
		fatalf("-network-dir is required")
	case *nodeIDStr == "":
		fatalf("-node-id is required")
	case *subnetIDStr == "":
		fatalf("-subnet-id is required")
	}

	nodeID, err := ids.NodeIDFromString(*nodeIDStr)
	if err != nil {
		fatalf("invalid -node-id %q: %v", *nodeIDStr, err)
	}
	if _, err := ids.FromString(*subnetIDStr); err != nil {
		fatalf("invalid -subnet-id %q (expected cb58 SubnetID): %v", *subnetIDStr, err)
	}

	// Outer context bounds the whole operation (read + restart + a margin beyond the
	// health wait). WaitForHealthy gets its own deadline-bearing context below.
	ctx, cancel := context.WithTimeout(context.Background(), *healthTimeout+3*time.Minute)
	defer cancel()

	net, err := tmpnet.ReadNetwork(ctx, logging.NoLog{}, *networkDir)
	if err != nil {
		fatalf("read network %q: %v", *networkDir, err)
	}
	node, err := net.GetNode(nodeID)
	if err != nil {
		fatalf("node %s not found in network: %v", nodeID, err)
	}
	preStake := node.StakingAddress.String()
	preURI := node.GetAccessibleURI()

	// 1) Pin a per-node process runtime config with ReuseDynamicPorts so node1 keeps
	//    its HTTP/RPC port. Copy AvalancheGoPath/PluginDir from the network default so
	//    the node still knows where its binary + plugins are (a partial RuntimeConfig
	//    would shadow the default entirely — see Node.getRuntimeConfig).
	def := net.DefaultRuntimeConfig.Process
	if def == nil {
		fatalf("network default runtime is not a process runtime (kube is unsupported here)")
	}
	node.RuntimeConfig = &tmpnet.NodeRuntimeConfig{
		Process: &tmpnet.ProcessRuntimeConfig{
			AvalancheGoPath:   def.AvalancheGoPath,
			PluginDir:         def.PluginDir,
			ReuseDynamicPorts: true,
		},
	}

	// 2) Add the subnet to this node's track-subnets (preserving any existing entries).
	if node.Flags == nil {
		node.Flags = tmpnet.FlagsMap{}
	}
	before := node.Flags[config.TrackSubnetsKey]
	after := mergeSubnet(before, *subnetIDStr)
	node.Flags[config.TrackSubnetsKey] = after

	log.Printf("node            %s", nodeID)
	log.Printf("network-dir     %s", *networkDir)
	log.Printf("track-subnets   %q -> %q", before, after)
	log.Printf("reuse-dyn-ports on (HTTP/RPC port preserved; STAKING port WILL change)")

	if *dryRun {
		log.Printf("dry-run: not restarting; no changes persisted")
		return
	}

	// 3) Restart ONLY this node. Node.Restart persists this node's config (Write) then
	//    stops+starts its process; it does not touch any other node.
	log.Printf("restarting node %s (node0 is NOT touched)...", nodeID)
	if err := node.Restart(ctx); err != nil {
		fatalf("restart node %s: %v", nodeID, err)
	}

	// 4) Wait for health (needs a context with a deadline).
	hctx, hcancel := context.WithTimeout(context.Background(), *healthTimeout)
	defer hcancel()
	log.Printf("waiting up to %s for node to report healthy...", *healthTimeout)
	if err := node.WaitForHealthy(hctx); err != nil {
		fatalf("node %s did not become healthy: %v", nodeID, err)
	}

	// 5) Report refreshed endpoints. The staking address (and possibly URI) changed;
	//    emit machine-readable KEY=VALUE lines on stdout for the wrapper to persist.
	newStake, release, err := node.GetAccessibleStakingAddress(ctx)
	if err != nil {
		fatalf("read refreshed staking address: %v", err)
	}
	defer release()
	newURI := node.GetAccessibleURI()

	log.Printf("healthy. staking %s -> %s", preStake, newStake.String())
	log.Printf("healthy. uri     %s -> %s", preURI, newURI)
	log.Printf("NEXT: refresh NODE1_STAKE in run/env.sh + the sig-aggregator and relayer peer lists, then restart those services.")

	fmt.Printf("NODE1_STAKE=%s\n", newStake.String())
	fmt.Printf("NODE1_URI=%s\n", newURI)
}
