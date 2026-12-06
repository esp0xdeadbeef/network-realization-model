#!/usr/bin/env bash
# GAMP-ID: FS-981-HDS-010-SDS-010-SMS-030
# GAMP-SCOPE: construction-test
#
# shims are not allowed.
#
# An entrypoint that only delegates its assertions to another script hides what
# it proves, and an entrypoint that derives its case directory from its own
# basename can be silently repointed by a rename -- the two ways this repository
# has lost tests without a red job. This guard fails on either shape.
set -euo pipefail

# The shim guard is FS-981-HDS-010-SDS-010-SMS-030's entrypoint-resolution
# check, not FS-981-HDS-010-SDS-010-SMS-070's trace-chain citation check. The
# declaration and the behaviour must name the same row.
self_gamp_id="$(sed -n 's/^# GAMP-ID: //p' "${BASH_SOURCE[0]}" | head -n1)"
[[ "${self_gamp_id}" == "FS-981-HDS-010-SDS-010-SMS-030" ]] || {
  echo "FAIL GAMP-ID-SELF: ${BASH_SOURCE[0]##*/} declares '${self_gamp_id}', not FS-981-HDS-010-SDS-010-SMS-030" >&2
  exit 1
}
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
workspace_root="${NETWORK_WORKSPACE_ROOT:-$(cd "${repo_root}/.." && pwd)}"
python3 "${repo_root}/scripts/helpers/no-thin-shims.py" "${workspace_root}"
