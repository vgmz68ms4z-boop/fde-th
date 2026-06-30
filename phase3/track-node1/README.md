# track-node1 — add node1 to the L1 subnet via a single-node restart

Go tool that makes **only node1** start tracking the L1 subnet, using the avalanchego
`tmpnet` library directly instead of `tmpnetctl restart-network` (which bounces every
node and re-randomizes every dynamic port). node0 — the sole subnet signer for the
L1→P initiate leg and one of two primary signers for the P→L1 ack — is **never touched**,
so the L1 keeps producing throughout.

What it does:
1. `tmpnet.ReadNetwork(networkDir)` → `GetNode(node1)`.
2. Pins a per-node process runtime with `ReuseDynamicPorts=true` (copying
   `avalancheGoPath`/`pluginDir` from the network default so the binary path survives).
3. Adds the subnet to node1's `track-subnets` flag (preserving any existing entries).
4. `node.Restart(ctx)` (this node only) → `WaitForHealthy(ctx)`.
5. Prints the refreshed `NODE1_STAKE=` and `NODE1_URI=` on stdout.

**Port caveat (verified against `process_runtime.go`):** `ReuseDynamicPorts` preserves
only the **HTTP/RPC** port (`saveAPIPort`). The **staking** port is re-allocated on
restart, so node1's staking IP changes. Callers must refresh that IP wherever it is
pinned — `run/env.sh` `NODE1_STAKE`, the sig-aggregator `manually-tracked-peers`, and the
relayer peer list (it also reaches node1 by staking IP). `phase3/track-node1.sh` does all
of this; this binary only performs the restart and reports the new values.

## Build
Depends on the pinned `avalanchego` (tmpnet) + `icm-services` modules. Like `initl1`,
build inside a copy of the `icm-services` module:

```
cp main.go ~/work/icm-services/cmd/track-node1/main.go
cd ~/work/icm-services && go build -buildvcs=false -o ~/work/run/track-node1 ./cmd/track-node1
```

(`phase3/track-node1.sh` does this automatically.)

## Run
```
source ~/work/run/env.sh
run/track-node1 -network-dir "$(cd ~/work/run/networks/latest && pwd)" \
  -node-id "$NODE1_ID" -subnet-id "$SUBNET_ID" [-health-timeout 5m] [-dry-run]
```

`-dry-run` reads the network and prints the intended flag change **without** restarting or
persisting anything — use it to confirm the node/subnet are resolved before the live run.

Normally invoked via `phase3/track-node1.sh`, which builds, runs, persists `NODE1_STAKE`/
`NODE1_URI`, refreshes the sig-aggregator + relayer peer lists, and restarts both.
