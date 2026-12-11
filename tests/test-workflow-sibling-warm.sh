#!/usr/bin/env bash
set -euo pipefail
# GAMP-SCOPE: runner-only; not SMT acceptance evidence
#
# The "Check out sibling repositories" step warms each sibling's own stdenv
# before the store closes. That warm is what makes a cross-repository suite read
# its toolchain from the cache instead of rebuilding the bootstrap closure while
# the network is unavailable.
#
# The step is generated from a shell heredoc in the workflow YAML, so until now
# only a real CI run executed it. In run 46836478118 it printed, once per
# sibling,
#
#   line 168: system: unbound variable
#
# because the warm expression interpolated `${system}` and the step never set
# it. `set -u` killed the command substitution, `|| sib_drv=""` swallowed the
# failure, and every sibling warm was skipped silently. The trace test in that
# job failed for an unrelated citation defect, but the cache half of the
# invariant was already broken: a suite that needed the sibling stdenv would
# have had to build it with the store closed.
#
# This test extracts the owning step and runs its shell body against scratch
# repositories and a recording fake nix. It asserts that the step:
#
#   * resolves a system value before the loop and does not die on `set -u`;
#   * evaluates the sibling stdenv with an explicit system;
#   * passes --no-write-lock-file on that path-flake evaluation; and
#   * realises the resolved derivation instead of silently skipping it.
#
# No nix process, store, network or git remote is needed.

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
workflow="${repo_root}/.github/workflows/tests-matrix.yml"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

step="${tmp_dir}/sibling-warm.sh"
python3 - "${workflow}" "${step}" <<'PY'
import pathlib
import re
import sys
import textwrap

workflow, out = map(pathlib.Path, sys.argv[1:3])
lines = workflow.read_text().splitlines()
target = '      - name: "Check out sibling repositories"'
try:
    start = lines.index(target)
except ValueError:
    raise SystemExit(
        "cannot find the sibling checkout step in .github/workflows/tests-matrix.yml"
    )

run_at = None
for i in range(start + 1, len(lines)):
    if lines[i] == '        run: |':
        run_at = i
        break
    if lines[i].startswith('      - name:') or re.match(r'^  [a-z][a-z-]*:', lines[i]):
        break
if run_at is None:
    raise SystemExit("cannot find the run block of the sibling checkout step")

# The run body is indented eight spaces past the step's `run: |`; the comments
# that separate this step from the next one sit at six. Stop at the first
# non-empty line with less indentation, so those comments do not set the dedent
# margin and leave the body (and its heredoc terminator) indented.
end = len(lines)
for i in range(run_at + 1, len(lines)):
    line = lines[i]
    if line.strip() and len(line) - len(line.lstrip()) < 10:
        end = i
        break
out.write_text(textwrap.dedent("\n".join(lines[run_at + 1:end])) + "\n")
PY

sandbox="${tmp_dir}/sandbox"
workspace="${sandbox}/workspace"
main="${workspace}/network-main"
runner_temp="${sandbox}/runner-temp"
fake_bin="${tmp_dir}/bin"
mkdir -p "${main}" "${runner_temp}" "${fake_bin}"

# The step derives its sibling list from this repository's flake and lock. One
# sibling input is enough; the fake git creates the checkout it would fetch.
cat >"${main}/flake.nix" <<'FLAKE'
{
  inputs = {
    network-sibling.url = "github:esp0xdeadbeef/network-sibling";
  };
  outputs = _: { };
}
FLAKE
cat >"${main}/flake.lock" <<'LOCK'
{
  "nodes": {
    "root": { "inputs": { "network-sibling": "network-sibling" } },
    "network-sibling": {
      "locked": {
        "type": "github",
        "owner": "esp0xdeadbeef",
        "repo": "network-sibling",
        "rev": "1111111111111111111111111111111111111111"
      }
    }
  },
  "root": "root",
  "version": 7
}
LOCK

# `git init` creates the checkout that the real fetch/checkout would materialise.
# The sibling ships its own lock, so the step must not copy or create one.
cat >"${fake_bin}/git" <<'FAKE_GIT'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "init" ]]; then
  path="${*: -1}"
  mkdir -p "${path}"
  cat >"${path}/flake.nix" <<'SIBLING_FLAKE'
{ inputs = { nixpkgs.url = "github:NixOS/nixpkgs"; }; outputs = _: { }; }
SIBLING_FLAKE
  cat >"${path}/flake.lock" <<'SIBLING_LOCK'
{ "nodes": { "root": { "inputs": { "nixpkgs": "nixpkgs" } },
  "nixpkgs": { "locked": { "type": "github", "owner": "NixOS",
  "repo": "nixpkgs", "rev": "2222222222222222222222222222222222222222" } } },
  "root": "root", "version": 7 }
SIBLING_LOCK
fi
exit 0
FAKE_GIT

# Record every invocation. The system query answers like a real Nix; the stdenv
# expression answers with a derivation that the fake nix-store then "realises".
cat >"${fake_bin}/nix" <<'FAKE_NIX'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${FAKE_NIX_LOG:?}"
case "$*" in
  *builtins.currentSystem*) printf 'x86_64-linux\n' ;;
  *legacyPackages*)         printf '/nix/store/fake-sibling-stdenv.drv\n' ;;
  *)                        printf '/nix/store/fake-path\n' ;;
esac
FAKE_NIX

cat >"${fake_bin}/nix-store" <<'FAKE_NIX_STORE'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${FAKE_NIX_STORE_LOG:?}"
exit 0
FAKE_NIX_STORE

chmod +x "${fake_bin}/git" "${fake_bin}/nix" "${fake_bin}/nix-store"

nix_log="${tmp_dir}/nix.log"
nix_store_log="${tmp_dir}/nix-store.log"
: >"${nix_log}"
: >"${nix_store_log}"

set +e
(
  cd "${main}"
  env \
    GITHUB_WORKSPACE="${main}" \
    RUNNER_TEMP="${runner_temp}" \
    sib_seen="" \
    PATH="${fake_bin}:${PATH}" \
    FAKE_NIX_LOG="${nix_log}" \
    FAKE_NIX_STORE_LOG="${nix_store_log}" \
    bash "${step}"
) >"${tmp_dir}/output" 2>&1
status=$?
set -e

if (( status != 0 )); then
  echo "FAIL sibling-warm: the step exited ${status}" >&2
  sed 's/^/  /' "${tmp_dir}/output" >&2
  exit 1
fi

if grep -q 'unbound variable' "${tmp_dir}/output"; then
  echo "FAIL sibling-warm: the step used an unset shell variable" >&2
  sed 's/^/  /' "${tmp_dir}/output" >&2
  exit 1
fi

if ! grep -q 'builtins.currentSystem' "${nix_log}"; then
  echo "FAIL sibling-warm: the step never resolved a system value" >&2
  sed 's/^/  /' "${nix_log}" >&2
  exit 1
fi

warm_line="$(grep 'legacyPackages' "${nix_log}" | tail -n1 || true)"
if [[ -z "${warm_line}" ]]; then
  echo "FAIL sibling-warm: the step never evaluated the sibling stdenv" >&2
  sed 's/^/  /' "${nix_log}" >&2
  exit 1
fi

if [[ "${warm_line}" != *"--no-write-lock-file"* ]]; then
  echo "FAIL sibling-warm: the sibling stdenv evaluation is not lock-file read-only" >&2
  sed 's/^/  /' <<<"${warm_line}" >&2
  exit 1
fi

if [[ "${warm_line}" != *"x86_64-linux"* ]]; then
  echo "FAIL sibling-warm: the sibling stdenv evaluation did not use the resolved system" >&2
  sed 's/^/  /' <<<"${warm_line}" >&2
  exit 1
fi

if ! grep -q 'fake-sibling-stdenv.drv' "${nix_store_log}"; then
  echo "FAIL sibling-warm: the resolved stdenv was not realised" >&2
  sed 's/^/  /' "${nix_store_log}" >&2
  exit 1
fi

grep -q 'sibling stdenv realised: fake-sibling-stdenv' "${tmp_dir}/output" || {
  echo "FAIL sibling-warm: the step did not report the realised stdenv" >&2
  sed 's/^/  /' "${tmp_dir}/output" >&2
  exit 1
}

# This is the cache invariant, not a convenience: every lock the scratch
# checkouts started with must still be there, unchanged, and no new one may
# appear beside a flake.
[[ -f "${main}/flake.lock" ]] || {
  echo "FAIL sibling-warm: the main checkout lost its flake.lock" >&2
  exit 1
}
[[ -f "${workspace}/network-sibling/flake.lock" ]] || {
  echo "FAIL sibling-warm: the sibling checkout has no flake.lock" >&2
  exit 1
}
if [[ "$(find "${workspace}" -name flake.lock | wc -l)" != 2 ]]; then
  echo "FAIL sibling-warm: the step created or removed a flake.lock" >&2
  find "${workspace}" -name flake.lock -print >&2
  exit 1
fi

echo "PASS sibling-warm defines its system, evaluates read-only, and realises the stdenv"
