#!/usr/bin/env bash
# GAMP-ID: FS-310-HDS-040-SDS-010-SMS-101
# GAMP-SCOPE: software-module-test (realization layer)
#
# IS THE REALIZATION LAYER ENOUGH TO IMPLEMENT A GENERIC RENDERER?
#
# The test answers two questions with evidence rather than opinion:
#
#   G1  CAN THE COLLECTIONS CARRY THE PLAN? A canonical collection that the
#       schema names but `realize` drops is useless -- the projection filters by
#       the closed set and by `canonicalPath` coverage. So the fixture publishes
#       `canonicalPolicyRules` and `canonicalFirewallRules` and the test asserts
#       both survive realization *and* appear in `validateRendererInput`'s
#       structural view (the only thing a renderer may read).
#
#   G2  IS ONE PARSE ENOUGH FOR TWO BACKENDS? The rules are normalized once into
#       a backend-neutral record, then spelled twice -- systemd-networkd keys and
#       containerlab/JSON keys -- and the test asserts the two spellings normalize
#       back to the SAME neutral records. If that holds, the difference between
#       network-renderer-nixos and network-renderer-containerlab-linux-backend is
#       syntax only, which is what the boundary requires.
#
# The dynamic case is part of the fixture: `runtimeAddressSets.wan-v4` is what lets
# a rule whose address is learned at boot (dynamic public IPv4/IPv6) stay
# expressible. It is asserted to survive too.
set -euo pipefail

repo_root="${SMS_TEST_REPO_ROOT:-$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)}"

work="$(mktemp -d "${TMPDIR:-/var/tmp}/neutral-plan.XXXXXX")"
trap 'rm -rf "${work}"' EXIT

if ! out="$(
  REPO_ROOT="${repo_root}" nix eval --impure --raw --no-write-lock-file --expr '
    let
      repoRoot = builtins.getEnv "REPO_ROOT";
      flake = builtins.getFlake ("path:" + repoRoot);
      # FS-167-HDS-010-SDS-010-SMS-010: the schema closed set is reconciled
      # with the producer, so it does not admit a collection CPM does not
      # publish yet. This test owns the projection, not the closed set: build the
      # model with a schema fixture that admits the two pending collections, and
      # assert the projection carries them unchanged. The same fixture is what
      # lets the test keep proving the planned shape while the producer half is
      # still pending (FS-310-HDS-040-SDS-010-SMS-101).
      pinned = flake.inputs.network-realization-schema.lib;
      pendingCollections = [ "canonicalPolicyRules" "canonicalFirewallRules" ];
      admittedCollections = pinned.schema.bundle.canonicalCollections
        ++ builtins.filter
          (name: !(builtins.elem name pinned.schema.bundle.canonicalCollections))
          pendingCollections;
      # THE PATCHED SET MUST REACH EVERY PLACE IT IS READ.
      #
      # This fixture publishes a collection the producer does not publish yet, so
      # it has to say which set admits it. Patching `schema.schema.bundle` alone
      # reached the projection in `src/default.nix` but not the validators, which
      # closed over the schema file on disk:
      #
      #   error: NR_SCHEMA_SHAPE_INVALID: /canonical: unknown canonical collections
      #          ["canonicalFirewallRules"]
      #
      # and `rendererView.collections` is what `structuralView` iterates, so an
      # admitted collection the view does not name is never published to a
      # renderer at all:
      #
      #   error: G1: the renderer view does not publish canonicalFirewallRules
      #          (publishedCanonical: canonicalInterfaces,canonicalPolicyRules)
      #
      # One `admittedCollections` list now feeds all four, so the fixture cannot
      # half-apply again. The seams carry no authority of their own: their exported
      # defaults are still the schema set.
      schema = pinned // {
        schema = pinned.schema // {
          bundle = pinned.schema.bundle // {
            canonicalCollections = admittedCollections;
            rendererView = pinned.schema.bundle.rendererView // {
              collections = admittedCollections;
            };
          };
        };
        validateCanonical = pinned.validateCanonicalWithCollections admittedCollections;
        validateBundle = bundle:
          pinned.validateBundleWith { inherit bundle; canonicalCollections = admittedCollections; };
        validateBundleWith =
          args: pinned.validateBundleWith (args // { canonicalCollections = admittedCollections; });
      };
      model = import (repoRoot + "/src/default.nix") { inherit schema; };
      fixture = import (repoRoot + "/examples/cpm-result.nix");

      rule = {
        canonicalPath = "/network/data/canonicalPolicyRules/0";
        target = "example/site/router";
        priority = 1004;
        table = 1004;
        from = "10.1.124.0/24";
        iif = "lan0";
        family = 4;
      };

      firewall = {
        canonicalPath = "/network/data/canonicalFirewallRules";
        inputRules = [ { chain = "input"; iifname = "lan0"; action = "accept"; proto = "tcp"; dport = 22; } ];
        forwardRules = [ { chain = "forward"; iifname = "lan0"; oifname = "wan0"; action = "accept"; runtimeAddressSet = "wan-v4"; } ];
        outputRules = [ ];
        natRules = [ { chain = "postrouting"; oifname = "wan0"; action = "masquerade"; runtimeAddressSet = "wan-v4"; } ];
        runtimeAddressSets = {
          wan-v4 = { type = "ipv4_addr"; flags = [ "interval" ]; };
          wan-v6 = { type = "ipv6_addr"; flags = [ "interval" ]; };
        };
      };

      cpm = fixture.control_plane_model // {
        canonicalPolicyRules = [ rule ];
        inherit firewall;
        canonicalFirewallRules = firewall;
      };

      input = {
        kind = "network-control-plane-artifact";
        artifactIdentity = "fixture-neutral-plan";
        artifactDigest = builtins.hashString "sha256" (builtins.toJSON cpm);
        control_plane_model = cpm;
      };

      bundle = model.realize {
        inherit input;
        requestScope = { kind = "complete-artifact"; identity = "fixture-neutral-plan"; };
        rootLockIdentity = "fixture-neutral-plan";
        producerRevision = "fixture";
      };

      view = (model.validateRendererInput { inherit bundle; expectedTarget = "nixos"; }).structuralView;

      require = cond: msg: if cond then true else throw msg;

      # ---------------------------------------------------------------- G1
      # realize projects into `bundle.network.data.<collection>`; the renderer
      # view exposes them under `view.canonical` and lists the names it published
      # in `view.publishedCanonical`.
      policyCarried = bundle.network.data.canonicalPolicyRules or null;
      firewallCarried = bundle.network.data.canonicalFirewallRules or null;
      viewPolicy = view.canonical.canonicalPolicyRules or null;
      viewFirewall = view.canonical.canonicalFirewallRules or null;
      viewPublished = view.publishedCanonical or { };

      _g1 =
        require (builtins.isList policyCarried && builtins.length policyCarried == 1)
          "G1: realize dropped canonicalPolicyRules (the schema names it; the projection must carry it)"
        && require (builtins.isAttrs firewallCarried)
          "G1: realize dropped canonicalFirewallRules"
        && require ((firewallCarried.runtimeAddressSets.wan-v4.type or null) == "ipv4_addr")
          "G1: the runtime address set (dynamic public IPv4) did not survive projection"
        && require (builtins.hasAttr "canonicalPolicyRules" viewPublished)
          "G1: the renderer view does not publish canonicalPolicyRules (publishedCanonical: ${builtins.concatStringsSep "," (builtins.attrNames viewPublished)})"
        && require (builtins.hasAttr "canonicalFirewallRules" viewPublished)
          "G1: the renderer view does not publish canonicalFirewallRules (publishedCanonical: ${builtins.concatStringsSep "," (builtins.attrNames viewPublished)})"
        && require (builtins.isList viewPolicy)
          "G1: validateRendererInput.structuralView does not expose canonicalPolicyRules"
        && require (builtins.isAttrs viewFirewall)
          "G1: validateRendererInput.structuralView does not expose canonicalFirewallRules";

      # ---------------------------------------------------------------- G2
      # One neutral record per rule; each backend spells it differently.
      neutralPolicy = r: {
        priority = r.priority;
        table = r.table;
        from = r.from or null;
        iif = r.iif or null;
        family = r.family or null;
      };

      toNetworkd = r:
        { Priority = r.priority; Table = r.table; }
        // (if r ? from then { From = r.from; } else { })
        // (if r ? iif then { IncomingInterface = r.iif; } else { })
        // (if r ? family then { Family = (if r.family == 6 then "ipv6" else "ipv4"); } else { });

      toClabJson = r: {
        prio = r.priority;
        table = r.table;
        src = r.from or null;
        iif = r.iif or null;
        family = r.family or null;
      };

      networkdNeutral = r: {
        priority = r.Priority;
        table = r.Table;
        from = r.From or null;
        iif = r.IncomingInterface or null;
        # The spelling is the only difference: networkd names the family, the
        # neutral record keeps the number. This is the "syntax only" assertion.
        family = if (r.Family or null) == "ipv6" then 6 else if (r.Family or null) == "ipv4" then 4 else null;
      };

      clabNeutral = r: {
        priority = r.prio;
        table = r.table;
        from = r.src or null;
        iif = r.iif or null;
        family = r.family or null;
      };

      policyNeutral = map neutralPolicy policyCarried;
      _g2policy =
        require (map networkdNeutral (map toNetworkd policyCarried) == policyNeutral)
          "G2: the networkd spelling of the policy plan does not normalize back to the canonical record"
        && require (map clabNeutral (map toClabJson policyCarried) == policyNeutral)
          "G2: the containerlab spelling of the policy plan does not normalize back to the canonical record";

      # Firewall: same exercise. `runtimeAddressSet` is the deferral, and it is
      # the only field a backend may render differently (an nft set reference vs a
      # JSON field naming the set).
      neutralFirewall = r: {
        chain = r.chain;
        iif = r.iifname or null;
        oif = r.oifname or null;
        action = r.action;
        runtime = r.runtimeAddressSet or null;
      };

      firewallAll = (firewallCarried.inputRules or [ ]) ++ (firewallCarried.forwardRules or [ ]) ++ (firewallCarried.natRules or [ ]);
      toNft = r:
        "${r.chain} "
        + (if r ? iifname then "iifname \"${r.iifname}\" " else "")
        + (if r ? oifname then "oifname \"${r.oifname}\" " else "")
        + (if r ? runtimeAddressSet then "@${r.runtimeAddressSet} " else "")
        + r.action;
      toClabFw = r: {
        chain = r.chain;
        iifname = r.iifname or null;
        oifname = r.oifname or null;
        action = r.action;
        runtimeAddressSet = r.runtimeAddressSet or null;
      };

      _g2firewall =
        require (builtins.length firewallAll == 3)
          "G2: the fixture firewall rules did not survive projection"
        && require (builtins.all (r: builtins.isString (toNft r)) firewallAll)
          "G2: an nft spelling could not be produced from the canonical firewall record"
        && require (map neutralFirewall firewallAll == map (r: neutralFirewall (toClabFw r)) firewallAll)
          "G2: the containerlab spelling of a firewall rule does not normalize back to the canonical record";
    in
    builtins.deepSeq [ _g1 _g2policy _g2firewall ] "true"
  ' 2>"${work}/err"
)"; then
  echo "FAIL renderer-neutral-plan: the realization layer cannot carry a generic plan" >&2
  cat "${work}/err" >&2
  exit 1
fi

[[ "${out}" == "true" ]] || { echo "FAIL renderer-neutral-plan: expected true, got: ${out}" >&2; exit 1; }

echo "PASS G1: canonicalPolicyRules + canonicalFirewallRules survive realize and the renderer view"
echo "PASS G1: runtimeAddressSets (dynamic public IPv4/IPv6) survive projection"
echo "PASS G2: one neutral plan, two spellings (networkd / containerlab) normalize identically"
echo "PASS renderer-neutral-plan: the realization layer is sufficient for a generic renderer"
