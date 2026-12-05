#!/usr/bin/env bash
# GAMP-ID: FS-173-HDS-010-SDS-010-SMS-040
# GAMP-SCOPE: software-module-test
#
# SPEC:   GAMP/SMS/FS-173-HDS-010-SDS-010-SMS-040.md
# OWNER:  network-realization-model
# MODULE: the realization-model row of the FS-173 layer boundary contract
#
# positive   a control-plane artifact envelope realizes a bundle bound to the
#            consumed CPM identity and digest
# negative 1 a bare control plane model is rejected with
#            NR_REQUIRED_AUTHORITY_MISSING
# negative 2 a raw intent is rejected the same way
# negative 3 a renderer artifact is rejected the same way
# recovery   wrapping the same bare model in the envelope realizes it
set -euo pipefail

repo_root="${SMS_TEST_REPO_ROOT:-$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)}"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

fail() {
  printf 'FAIL realization-model-boundary: %s\n' "$*" >&2
  exit 1
}

system="$(nix eval --no-write-lock-file --impure --raw --expr 'builtins.currentSystem')"

report="${tmp_dir}/report.json"
if ! RM_REPO="${repo_root}" nix eval --no-write-lock-file --impure --json --expr '
  let
    f = builtins.getFlake ("path:" + builtins.getEnv "RM_REPO");
    envelope = import (builtins.getEnv "RM_REPO" + "/examples/cpm-result.nix");
    bundle = f.lib.realize {
      input = envelope;
      requestScope = { kind = "complete-artifact"; identity = "fs173-boundary"; };
      rootLockIdentity = "fs173-boundary-lock";
      producerRevision = "fs173-boundary";
    };
  in
  {
    sourceIdentityMatches = bundle.sources.cpm.identity == envelope.artifactIdentity;
    sourceDigestMatches =
      bundle.sources.cpm.digest
      == builtins.hashString "sha256" (builtins.toJSON envelope.control_plane_model);
    validationBound = bundle.validation.artifactIdentity == bundle.bundleIdentity;
    hasCoverageIdentity = (bundle.coverageIdentity or "") != "";
  }
' >"${report}" 2>"${tmp_dir}/positive.err"; then
  fail "the control-plane artifact envelope did not realize a bundle:
$(cat "${tmp_dir}/positive.err")"
fi

jq -e '.sourceIdentityMatches' "${report}" >/dev/null \
  || fail "the bundle source identity is not the accepted CPM artifact identity"
jq -e '.sourceDigestMatches' "${report}" >/dev/null \
  || fail "the bundle source digest is not the accepted CPM content digest"
jq -e '.validationBound' "${report}" >/dev/null \
  || fail "the bundle validation is not bound to the bundle identity"
jq -e '.hasCoverageIdentity' "${report}" >/dev/null \
  || fail "the bundle carries no coverage identity"

run_negative() {
  local class="$1"
  local name="$2"
  local out="${tmp_dir}/${name}.out"
  local err="${tmp_dir}/${name}.err"

  set +e
  RM_REPO="${repo_root}" RM_CLASS="${class}" nix eval --no-write-lock-file --impure --json --expr '
    let
      f = builtins.getFlake ("path:" + builtins.getEnv "RM_REPO");
      envelope = import (builtins.getEnv "RM_REPO" + "/examples/cpm-result.nix");
      foreign = {
        bare-model = envelope.control_plane_model;
        intent = { esp0xdeadbeef.site-a = { }; };
        renderer = { renderedHost.netdevs = { }; renderedNetworks = { }; };
      }.${builtins.getEnv "RM_CLASS"};
      bundle = f.lib.realize {
        input = foreign;
        requestScope = { kind = "complete-artifact"; identity = "fs173-boundary"; };
        rootLockIdentity = "fs173-boundary-lock";
        producerRevision = "fs173-boundary";
      };
    in
    builtins.deepSeq bundle.bundleIdentity true
  ' >"${out}" 2>"${err}"
  local rc=$?
  set -e

  ((rc != 0)) || fail "${name}: the foreign input realized a bundle instead of failing"
  grep -Fq 'NR_REQUIRED_AUTHORITY_MISSING' "${err}" || fail "${name}: the rejection did not carry NR_REQUIRED_AUTHORITY_MISSING
$(cat "${err}")"
  [[ ! -s "${out}" ]] || fail "${name}: the rejected input still produced a bundle"
}

run_negative bare-model bare-control-plane-model
run_negative intent raw-intent
run_negative renderer renderer-output

recovery="${tmp_dir}/recovery.json"
if ! RM_REPO="${repo_root}" nix eval --no-write-lock-file --impure --json --expr '
  let
    f = builtins.getFlake ("path:" + builtins.getEnv "RM_REPO");
    envelope = import (builtins.getEnv "RM_REPO" + "/examples/cpm-result.nix");
    wrapped = {
      kind = "network-control-plane-artifact";
      artifactIdentity = "recovered";
      artifactDigest = builtins.hashString "sha256" (builtins.toJSON envelope.control_plane_model);
      control_plane_model = envelope.control_plane_model;
    };
    bundle = f.lib.realize {
      input = wrapped;
      requestScope = { kind = "complete-artifact"; identity = "fs173-boundary"; };
      rootLockIdentity = "fs173-boundary-lock";
      producerRevision = "fs173-boundary";
    };
  in
  bundle.sources.cpm.identity == "recovered"
' >"${recovery}" 2>"${tmp_dir}/recovery.err"; then
  fail "wrapping the same bare model in the envelope did not realize:
$(cat "${tmp_dir}/recovery.err")"
fi
jq -e '. == true' "${recovery}" >/dev/null || fail "the recovered bundle did not name the recovered identity"

echo "PASS realization-model-boundary"
