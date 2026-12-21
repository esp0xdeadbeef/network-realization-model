# network-realization-model

Realizes a control-plane artifact into one validated canonical realization bundle with deterministic identity, canonical collections, coverage, provenance and renderer-input validation.

## Contract

The authoritative requirements and ownership matrix are in the canonical FS:
`network-codex-agent/GAMP/FS/README.md`. This repository's FS coverage:
FS-025 FS-050 FS-080 FS-090 FS-100 FS-110 FS-140 FS-161 FS-162 FS-167 FS-171 FS-173 FS-315 FS-770

Every renderer/model layer consumes only its declared upstream contract (one
validated canonical realization bundle plus optional validated platform binding
for renderers); raw intent/inventory/CPM authority is never a renderer input.
Invalid, partial or ambiguous input fails visibly at the owning layer. Outputs
are deterministic and fail closed.

## API / usage

`lib.realize`, `.validateRendererInput`, `.validatePlatformBindingAgainstBundle`, `.structuralViewFor`, `.coverageRowsFor`; packages `example-bundle` and `real-bundle`.

## Tests

```bash
./run-all-tests.sh
```

The suite is FS-driven and lives in `tests/`:
`tests/test_realization_contract.sh`.
