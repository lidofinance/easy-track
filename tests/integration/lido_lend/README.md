# Lido Lend Easy Track scenarios

Without `LIDO_LEND_ARTIFACTS_DIR`, the suite uses local lending stubs. With it, the suite reads deployment
artifacts and exercises lending contracts through mainnet Easy Track and its EVMScriptExecutor on Anvil.
Every recorded market is parameterized through the scenarios; cross-market tests use two market IDs.

The loader accepts historical protocol/market artifacts and version-1 typed market artifacts from Solidity
recipes. It checks deployment identity, chain, core, market parameters and market ID; fork fixtures additionally
check contract code and governance bindings.

## Attach to a prepared Anvil

```sh
ATTACH_EXTERNAL_NODE=true \
LIDO_LEND_ARTIFACTS_DIR=/path/to/lend-markets/deployed/mainnet \
poetry run brownie test tests/integration/lido_lend --network mainnet-fork -q
```

The artifacts must describe the contracts on that node. Keep markets inert to exercise activation:
activation scenarios skip already-active markets. `ATTACH_EXTERNAL_NODE` enables Brownie's Anvil backend
and trace compatibility. The node must run with `--steps-tracing`.

With `LENDING_DIR` set to the lending checkout the artifacts come from, a regression test also runs lending's
`make test-fork` against the same node after activation and saves its output under `reports/lido-lend/`;
without it that test is skipped.

Activation deploys and funds a Preseeder. `LIDO_LEND_PRESEEDER` selects an existing one;
`LIDO_LEND_PRESEED_FUNDER` overrides the impersonated token funder.

## Local stub scenarios

```sh
poetry run brownie test tests/integration/lido_lend --network mainnet-fork -q
```

Leave `LIDO_LEND_ARTIFACTS_DIR` and `ATTACH_EXTERNAL_NODE` unset for this mode.
