# initl1 — finish Phase 1 (initialize + initializeValidatorSet)

Go tool that (1) calls `ValidatorManager.initialize` and (2) builds the P-Chain
`SubnetToL1Conversion` warp message, gets it signed via the signature-aggregator HTTP API,
and delivers it to `initializeValidatorSet` via the Warp tx predicate. Mirrors
`icm-contracts/tests/utils` `InitializeValidatorManager` + `InitializeValidatorSet`.

It depends on the pinned `icm-services` module (avalanchego/subnet-evm warp packages + Go
bindings). To build, drop `main.go` into a copy of that module and build there:

```
cp main.go <icm-services-copy>/cmd/initl1/main.go
cd <icm-services-copy> && go build -buildvcs=false -o ~/work/run/initl1 ./cmd/initl1
```

Run: see `phase1/initl1/run-example.txt` / the flags in `main.go`.
