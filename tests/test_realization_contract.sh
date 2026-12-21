#!/usr/bin/env bash
# FS IDs: FS-025 FS-050 FS-080 FS-090 FS-100 FS-110 FS-140 FS-161 FS-162 FS-167 FS-171 FS-173 FS-315 FS-770
set -euo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
workspace_root="$(cd "${repo_root}/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/var/tmp}/realization-contract.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

example_dir="${workspace_root}/network-labs/examples/single-wan-uplink-static-egress"

REALIZATION_INTENT_PATH="${example_dir}/intent.nix" \
REALIZATION_INVENTORY_PATH="${example_dir}/inventory-nixos.nix" \
nix eval --extra-experimental-features 'nix-command flakes' --impure --json --no-write-lock-file \
  --override-input network-labs "path:${workspace_root}/network-labs" \
  --override-input network-forwarding-model "path:${workspace_root}/network-forwarding-model" \
  --override-input network-compiler "path:${workspace_root}/network-compiler" \
  "path:${workspace_root}/network-control-plane-model#lib.x86_64-linux" --apply '
    lib: lib.compileAndBuildFromPaths {
      inputPath = builtins.getEnv "REALIZATION_INTENT_PATH";
      inventoryPath = builtins.getEnv "REALIZATION_INVENTORY_PATH";
    }
  ' > "${tmp}/cpm.json" 2>"${tmp}/cpm.err" || { cat "${tmp}/cpm.err" >&2; exit 1; }

cat > "${tmp}/check.nix" <<'NIX'
model: let
  cpmFile = builtins.getEnv "REALIZATION_CPM_FILE";
  cpm = builtins.fromJSON (builtins.readFile cpmFile);
  input = {
    kind = "network-control-plane-artifact";
    artifactIdentity = "realization-contract-cpm";
    artifactDigest = builtins.hashString "sha256" (builtins.toJSON cpm.control_plane_model);
    inherit (cpm) control_plane_model;
    authorityConflicts = [ ];
    provenance = { producer = "realization-contract"; source = "network-labs-example"; };
  };
  args = {
    inherit input;
    requestScope = { kind = "complete-artifact"; identity = "lab-host"; };
    rootLockIdentity = "realization-contract-lock";
    producerRevision = "fixture";
  };
  bundle = model.realize args;
  bundleAgain = model.realize args;
  validated = model.validateRendererInput { inherit bundle; expectedTarget = "nixos"; };
  tampered = bundle // {
    canonical = bundle.canonical // {
      canonicalRoutes = [ ];
    };
  };
  collections = [
    "canonicalFirewallRules" "canonicalForwarding" "canonicalInterfaces" "canonicalOverlays"
    "canonicalPolicyRules" "canonicalRoutes" "canonicalRuntimeTargets" "canonicalSites"
  ];
  canonicalPreserved = builtins.all (name: bundle.canonical.${name} == cpm.control_plane_model.${name}) collections;
in {
  deterministic = bundle.bundleIdentity == bundleAgain.bundleIdentity;
  validRelease = bundle.validation.valid == true && bundle.validation.artifactIdentity == bundle.bundleIdentity;
  scopeBound = bundle.requestScope.identity == "lab-host" && bundle.validation.scopeIdentity == "lab-host";
  provenanceBound = builtins.isString (bundle.provenance.producer or null)
    && builtins.isString (bundle.provenance.transformationRuleSet or null)
    && (bundle.provenance.sourceArtifactDigest or null) == input.artifactDigest;
  coverageBound = builtins.isString (bundle.coverageIdentity or null) && builtins.stringLength bundle.coverageIdentity == 64;
  canonicalPreserved = canonicalPreserved;
  rendererInputAccepted = validated.bundleIdentity == bundle.bundleIdentity && validated.expectedTarget == "nixos" && builtins.elem "network" validated.rendererInput.withheld;
  tamperedRejected = !(builtins.tryEval (builtins.deepSeq (model.validateRendererInput { bundle = tampered; expectedTarget = "nixos"; }) true)).success;
  invalidInputRejected = !(builtins.tryEval (builtins.deepSeq (model.realize (args // { input = { }; })) true)).success;
  failClosed = !(builtins.tryEval (builtins.deepSeq (model.realize (args // { requestScope = { kind = "bad"; identity = ""; }; })) true)).success;
}
NIX

result="$(REALIZATION_CPM_FILE="${tmp}/cpm.json" nix eval --extra-experimental-features 'nix-command flakes' --impure --json --no-write-lock-file \
  --override-input network-realization-schema "path:${workspace_root}/network-realization-schema" \
  --override-input network-control-plane-model "path:${workspace_root}/network-control-plane-model" \
  --override-input network-labs "path:${workspace_root}/network-labs" \
  "path:${repo_root}#lib" --apply "$(cat "${tmp}/check.nix")" 2>"${tmp}/err")" || { cat "${tmp}/err" >&2; exit 1; }
python3 - "$result" <<'PY'
import json, sys
r = json.loads(sys.argv[1])
failed = [k for k, v in r.items() if v is not True]
if failed:
    raise SystemExit("FAIL realization contract: " + ", ".join(failed) + "\n" + json.dumps(r, indent=2))
print("PASS realization contract (identity/validation/provenance/coverage, canonical preservation, tamper/fail-closed)")
PY
