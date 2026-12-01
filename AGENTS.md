# AGENTS.md: network-realization-model

Instructions for AI agents working in this repository.

## CI: check the last GitHub Actions run, then fix what it reports

GitHub Actions is the source of truth for whether this repository is healthy.
The workflows live in `.github/workflows/`.

`ci.yml` runs on every push to `main`, on every pull request, and on demand.
It has one job:

- `flake-check` runs `nix flake check`, which builds this repository's `checks`
  outputs. Those checks *are* the test suite here.

### Before you start, and before you call a task done

```bash
gh run list --limit 5                # newest runs first
gh run view <run-id>                 # per-job pass/fail
gh run view <run-id> --log-failed    # only the failing step's output
```

Do not report work as complete while the newest run on `main` is red. Quote the
run id and its conclusion in your summary.

### Reproducing a failure

```bash
nix flake check -L --show-trace
```

### Fixing rules

1. Fix the root cause. A red job is a defect in this repository — never
   "pre-existing", "environmental", "a flake", or "not mine".
2. Never make a check pass by deleting it, weakening an assertion, or adding a
   skip. A check that passes because it stopped asserting is still a failure.
3. If the documentation a check asserts is stale, update the documentation *and*
   the check to the current contract.


## Fix It Upstream On `main` — Do Not Stop At "Blocked"

This repository is a contract/transformation stage: renderers depend on it, and it
depends on the CPM and the FS/HDS/SDS/SMS. A missing, wrong, or ambiguous fact
from either direction is **never** a reason to stop. It is the work, fixed on
`main`.

- **Fix the owning layer, on `main`, in this lane.** Walk the chain
  `URS -> FS -> HDS -> SDS -> SMS -> CMC -> SMT/SIT/HAT/SAT` to the lowest layer
  that is actually wrong and fix it there. A `SPEC_DEFECT`/`UPSTREAM_TRACE_GAP`
  that is labelled `NOT OK` and handed back is an unfinished lane, not a
  completion. A clean `git status` with an unlanded upstream gap is
  `COMMIT_BLOCKED`.
- **The contract carries fact sets, not node labels.** A fact a consumer must
  branch on (a role, a surface class, a capability) is a closed, named, set-valued
  field in the schema — a modeled object may carry more than one (an access space
  that is also a core). Do not let a consumer need a scalar label or a
  whole-record `facts` blob to reach a named fact: publish the named fact. If the
  shape does not exist, add it to the schema in this repository now.
- **Never widen the contract to smuggle meaning.** The schema defines *where* a
  fact lives and *that* it is present; it does not invent values, and the model
  projects the producer's values without re-deriving them. Do not add a field to
  "let the renderer figure it out" or re-derive a value the CPM already owns.
- **Supplier-owned layers are yours to fix now.** `GAMP/HDS/**`, `GAMP/SDS/**`,
  and `GAMP/SMS/**` are corrected by a `SPEC_MAINTENANCE` lane on `main`. Only
  `GAMP/URS/**` and `GAMP/FS/**` are user-owned: raise those as
  `URS_FS_CHANGE_REQUIRED` with the smallest proposed diff. A change that spans
  this repository and the CPM or a renderer lands with all of their tests in the
  same unit of work.
- **Never evade the check to look done.** No split strings, character lists,
  base64/escaped payloads, dynamic code generation, broad ignores, skipped
  assertions, weakened asserts, `|| true`, or allowlists that hide the gap. A
  check that passes because it stopped asserting is still red.
