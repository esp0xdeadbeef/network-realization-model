#!/usr/bin/env bash
# GAMP-ID: FS-380-HDS-020-SDS-010-SMS-050
# GAMP-SCOPE: software-module-test (realization layer)
#
# THE BUNDLE MUST CARRY EVERY FACT THE RENDERER MAY NOT INVENT.
#
# A renderer maps named canonical facts. When the bundle does not carry one, the
# renderer has exactly two options: emit nothing, or make the fact up. Every
# invention removed from `network-renderer-nixos` this week was a fact that had no
# home in the bundle, so the guard belongs HERE, at the layer that publishes it --
# not in a renderer-side scan and not in a renderer-side validator
# (`s88/.../policy-routing/fs370-validation.nix`, deleted in 515bc0a9).
#
# WHAT IS CHECKED, and why each one exists:
#
#   F1  the bundle realizes at least one runtime target (a check over zero
#       targets is the same class of bug as a suite over zero tests);
#   F2  every runtime target publishes `policyRoutingSources` and
#       `networkBehavior` -- without them the renderer cannot tell which
#       interfaces feed a policy table or what class a unit is, and the old code
#       answered both from interface topology;
#   F3  `policyRoutingSourcePrefixes` is published, and at least one target
#       carries a non-empty entry: this is the ingress `From` scope a downstream
#       selector needs, and the field the renderer now maps by direct read
#       (CPM 3d7b742 / 62d4354);
#   F4  every entry of it states an integer family (one of 4, 6) and a `prefix`
#       or a `sourceFile` -- never a bare string, because a consumer that has only
#       the text has to guess the family from a colon;
#   F5  a lane that publishes a table (`backingRef.lane.tableId`, with
#       `policyRouting != "none"`) publishes the SAME table on the interface
#       allocation: the rendered rule reads the allocation and the routes install
#       into the lane table, so two different numbers strand one direction
#       (FS-380-HDS-020-SDS-010-SMS-050, measured 2026-12-04).
#
# The bundle inspected is `.#real-bundle`: the production path, realized from a
# CPM that network-control-plane-model compiled from a real intent, not the
# hand-written fixture in examples/cpm-result.nix.
set -euo pipefail

repo_root="${SMS_TEST_REPO_ROOT:-$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)}"

fail() { echo "FAIL renderer-input-facts: $*" >&2; exit 1; }
pass() { echo "PASS $*"; }

work="$(mktemp -d "${TMPDIR:-/var/tmp}/realization-input-facts.XXXXXX")"
trap 'rm -rf "${work}"' EXIT

# `path:` IS A PATH INPUT OVERRIDE. It can resolve its inputs from the warm
# cache and refresh flake.lock even with the network closed, so the evaluation is
# read-only by flag. The CI wrapper enforces the same rule for every nix call;
# stating it here means a developer's focused run cannot write the lock either.
bundle_store="$(nix build --no-write-lock-file --no-link --print-out-paths "path:${repo_root}#real-bundle" 2>"${work}/build.err")" || {
  echo "FAIL renderer-input-facts: the real bundle could not be built" >&2
  cat "${work}/build.err" >&2
  exit 1
}
# `.#real-bundle` is a `writeText`, so the store path IS the JSON file; the
# directory form is accepted too, so the package shape can change without
# turning this case into a false failure.
if [[ -d "${bundle_store}" ]]; then
  bundle="${bundle_store}/bundle.json"
else
  bundle="${bundle_store}"
fi
[[ -s "${bundle}" ]] || fail "no bundle at ${bundle}"

# F1: the traversal found targets at all. `[.. | objects | select(has(...))]`
# scans every nesting level, so this does not assume an enterprise/site key.
targets="$(jq '[.. | objects | select(has("effectiveRuntimeRealization"))] | length' "${bundle}")"
(( targets > 0 )) || fail "the bundle carries no runtime target (F1); a check over zero targets proves nothing"
pass "F1: the bundle carries ${targets} runtime target(s)"

# F2: the two structural facts, on every target.
missing="$(jq -r '
  [.. | objects | select(has("effectiveRuntimeRealization"))
   | select(((.policyRoutingSources // null) | type) != "object" or ((.networkBehavior // null) | type) != "object")
   | (.unitName // .containerName // .role // "<unnamed>")] | join(", ")' "${bundle}")"
[[ -z "${missing}" ]] || fail "F2: runtime target(s) publish no policyRoutingSources/networkBehavior: ${missing}"
pass "F2: every runtime target publishes policyRoutingSources and networkBehavior"

# F3: the field exists where it is published, and is exercised at least once.
published="$(jq '[.. | objects | select(has("policyRoutingSourcePrefixes"))] | length' "${bundle}")"
(( published > 0 )) || fail "F3: no runtime target publishes policyRoutingSourcePrefixes; the renderer has no ingress scope to map (FS-380-HDS-020-SDS-010-SMS-050)"
entries="$(jq '[.. | objects | select(has("policyRoutingSourcePrefixes")) | .policyRoutingSourcePrefixes
             | to_entries[] | select((.value | length) > 0)] | length' "${bundle}")"
(( entries > 0 )) || fail "F3: policyRoutingSourcePrefixes is published but empty everywhere; a presence-only check would be vacuous"
pass "F3: ${published} target(s) publish policyRoutingSourcePrefixes, ${entries} interface(s) carry prefixes"

# F4: each entry states family + (prefix | sourceFile).
bad="$(jq -r '
  [.. | objects | select(has("policyRoutingSourcePrefixes")) | .policyRoutingSourcePrefixes
   | to_entries[] as $if
   | ($if.value // [])[]
   | select(
       (type != "object")
       or (((.family // null) | type) != "number")
       or (((.family) as $f | $f == 4 or $f == 6) | not)
       or ((((.prefix // null) | type) != "string") and (((.sourceFile // null) | type) != "string"))
     )
   | "\($if.key): \(tojson)"] | join(" | ")' "${bundle}")"
[[ -z "${bad}" ]] || fail "F4: source-prefix entries without an integer family and a prefix/sourceFile: ${bad}"
pass "F4: every source-prefix entry states its family and a prefix or sourceFile"

# F5: the lane table and the allocation agree.
mismatch="$(jq -r '
  [.. | objects | select(has("effectiveRuntimeRealization"))
   | (.effectiveRuntimeRealization.interfaces // {}) | to_entries[]
   | .value as $i
   | (($i.backingRef.lane.tableId // null)) as $laneTable
   | (($i.policyRoutingAllocation.tableId // null)) as $alloc
   | select(($laneTable | type) == "number")
   | select((($i.backingRef.lane.policyRouting // "") != "none"))
   | select($alloc != $laneTable)
   | "\(.key): lane=\($laneTable) alloc=\($alloc)"] | join(", ")' "${bundle}")"
[[ -z "${mismatch}" ]] || fail "F5: a lane publishes a table the interface allocation does not select (rule and route disagree): ${mismatch}"
pass "F5: every published lane table is the table its interface allocation selects"

# F6: a vhost NIC states its adapter names and device model. The renderer emits
# `-netdev tap,id=<containerAdapter>,ifname=<hostAdapter>` and
# `-device <model>,netdev=<containerAdapter>`; composing `tap-<nicId>` or
# defaulting the model in the renderer is what this fact exists to stop.
bad_nic="$(jq -r '
  [.. | objects | select(has("vmTargets")) | .vmTargets
   | to_entries[] as $host
   | ($host.value.nics // [])[]
   | select((.vhost // false) == true)
   | select(((.hostAdapter // null) | type) != "string"
            or ((.model // null) | type) != "string")
   | "\($host.key)/\(.nicId // "?"): hostAdapter=\(.hostAdapter // "-") model=\(.model // "-")"] | join(" | ")' "${bundle}")"
[[ -z "${bad_nic}" ]] || fail "F6: vhost NIC(s) without hostAdapter/model (a renderer would have to compose or default them): ${bad_nic}"
pass "F6: every vhost NIC states hostAdapter and model"

pass "renderer-input-facts: the bundle carries every fact the renderer maps"


# F7: THE RENDERER-INPUT CONTRACT, CHECKED BOTH WAYS.
#
# `lib/renderer-input-contract.nix` names the facts the NixOS renderer requires
# (and the optional ones it may use). Both directions matter:
#   * a REQUIRED fact that resolves nowhere means the renderer has nothing to map;
#   * a contract entry that resolves nowhere at all is dead weight -- bullshit in
#     the contract -- and fails the same way, so the contract cannot rot into a
#     wish list.
contract="$(nix eval --json --no-write-lock-file --impure --file "${repo_root}/lib/renderer-input-contract.nix")"
contract_out="$(jq -r --argjson contract "${contract}" -f "${repo_root}/tests/lib/renderer-input-contract.jq" "${bundle}")"
[[ -z "${contract_out}" ]] || fail "F7: renderer-input contract violations: ${contract_out}"
pass "F7: every renderer-input contract entry resolves against the bundle (required ones present)"


# F8: THE MODEL-CONTRACT FACTS A RENDERER USED TO CHECK ITSELF.
#
# `network-renderer-nixos/s88/ControlModule/render/model-contract-diagnostics.nix`
# produced four of these by reading `controlPlane.model` — the legacy direct-CPM
# shape a renderer may not consume (FS-310-HDS-040-SDS-010-SMS-100/101). The checks
# are real, so they live here, at the boundary that owns them: a violation is a
# producer defect the renderer must not paper over. The program is a file
# (`tests/lib/model-contract-checks.jq`) so the shell cannot mangle it.
contract_issues="$(jq -r -f "${repo_root}/tests/lib/model-contract-checks.jq" "${bundle}")"
[[ -z "${contract_issues}" ]] || fail "F8: model-contract facts missing from the realized bundle:
${contract_issues}"

pass "F8: model-contract facts (DNS recursion intent, reservation publication, PPPoE PD, IPv6 public ingress) are carried by the bundle"
