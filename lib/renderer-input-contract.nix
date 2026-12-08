# THE FACTS THE NIXOS RENDERER REQUIRES, AS DATA.
#
# TWO INPUT PROFILES, ONE CONTRACT. A renderer that can only digest the full
# enterprise model is not a renderer, and a renderer that can only do `wan -> lan`
# is not this one. Both must be renderable from the SAME closed contract:
#
#   profile = "minimal"  a plain router: `wan -> lan`, masquerade out of `wan`,
#                        DHCP/DNS served on `lan`. Every entry here must resolve
#                        for any realizable bundle; these are the facts without
#                        which no unit at all can be emitted.
#   profile = "full"     the enterprise CPM projected through
#                        network-realization-model: selectors, lanes, policy
#                        tables, per-family tables, source-prefixed rules. An
#                        entry here is required only when the bundle actually
#                        carries policy scope (see `hasPolicyScope` in the jq
#                        check); a minimal bundle is not asked for them.
#   scope = "binding"    supplied by the validated platform binding (VM NICs and
#                        their adapters), never by the canonical bundle.
#   scope = "variant"    alternative spellings of one fact (prefix | sourceFile).
#   pending = true       the collection is named and contract-tracked, but CPM does
#                        not publish it yet. The jq check skips it (it cannot be
#                        satisfied), and removing the flag is the acceptance of the
#                        producer change -- it is deliberately visible in the diff.
#
# A `wan -> lan` bundle is therefore legal with NO lane, NO policy table and NO
# policyRoutingSourcePrefixes; what it may never do is make the renderer invent a
# device name, a table, an on-link bit, a family or a source scope. Those are the
# entries below, and the jq check fails a contract entry that resolves nowhere in
# the full profile (dead weight) as well as a required one that is absent.
#
[
  # ---------------------------------------------------------------- target shape
  {
    path = [ "**" "effectiveRuntimeRealization" "interfaces" ];
    profile = "minimal";
    shape = "object";
    required = true;
    why = "the interfaces a target realizes; every route/rule the renderer emits is keyed by one";
  }
  {
    path = [ "**" "effectiveRuntimeRealization" "interfaces" "*" "runtimeIfName" ];
    profile = "minimal";
    shape = "string";
    required = true;
    why = "the device name the model assigns; the renderer never derives it from the map key";
  }
  {
    path = [ "**" "effectiveRuntimeRealization" "interfaces" "*" "interfaceClass" ];
    profile = "minimal";
    shape = "object";
    required = true;
    why = "edgeFacing/fabricFacing/coreFacing/exitFacing/uplinkLane; the renderer branches on these classes, never on names";
  }
  {
    path = [ "**" "policyRoutingSources" ];
    profile = "full";
    shape = "object";
    required = false;
    why = "which interfaces feed a policy table (FS-310-HDS-020-SDS-010-SMS-060)";
  }
  {
    path = [ "**" "networkBehavior" ];
    profile = "full";
    shape = "object";
    required = false;
    why = "isSelector/isUpstreamSelector/isPolicy/isAccessGateway -- the role facts";
  }
  {
    path = [ "**" "policyRoutingSourcePrefixes" ];
    profile = "full";
    shape = "object";
    required = false;
    why = "the source prefixes an ingress selects (FS-380-HDS-020-SDS-010-SMS-050); absent, the renderer has no `From` to map";
  }
  {
    path = [ "**" "policyRoutingSourcePrefixes" "*" "*" "family" ];
    profile = "full";
    shape = "number";
    required = false;
    why = "the family is a fact; a consumer must not read it out of the address text";
  }
  {
    path = [ "**" "policyRoutingSourcePrefixes" "*" "*" "prefix" ];
    profile = "full";
    shape = "string";
    required = false;
    scope = "variant";
    why = "one of prefix/sourceFile is present per entry (a runtime-sourced prefix has no address yet)";
  }
  {
    path = [ "**" "policyRoutingSourcePrefixes" "*" "*" "sourceFile" ];
    profile = "full";
    shape = "string";
    required = false;
    scope = "variant";
    why = "the other spelling: the prefix does not exist until the provider writes the file";
  }

  # ------------------------------------------------- the route collections
  {
    path = [ "**" "canonicalRoutes" ];
    profile = "full";
    shape = "array";
    required = false;
    pending = true;
    why = "THE ROUTE COLLECTION. The renderer reads `containerModel.canonicalRoutes` (container-networks.nix:5; policy-routing.nix groups lane routes by `route.lane`), but the realized bundle does not carry the collection today -- routes reach the renderer through each interface's `routes.ipv4/ipv6` instead. The per-interface entries below cover what the renderer maps now; this entry tracks the collection so the producer cannot add routes to it while the projection silently drops them, and it flips to required when CPM publishes it.";
  }
  {
    path = [ "**" "canonicalRoutes" "*" "dst" ];
    profile = "full";
    shape = "string";
    required = false;
    pending = true;
    why = "a canonical route states its destination; identity keys per schema `canonicalIdentities.canonicalRoutes` = target/family/dst/gateway/tableId/metric";
  }
  {
    path = [ "**" "canonicalRoutes" "*" "tableId" ];
    profile = "full";
    shape = "number";
    required = false;
    pending = true;
    why = "a canonical route states the table it installs into -- the fact the renderer must never elect";
  }
  {
    path = [ "**" "canonicalSites" ];
    profile = "full";
    shape = "object";
    required = false;
    pending = true;
    why = "the site collection the structural view is built from (canonicalSites.byEnterprise); the view carries it today only when the producer publishes it";
  }
  {
    path = [ "**" "canonicalInterfaces" ];
    profile = "full";
    shape = "array";
    required = false;
    pending = true;
    why = "the interface collection; the renderer maps interfaces, and a bundle without it is why renderer-openconfig cannot be produced (its README records exactly that)";
  }

  # ------------------------------------------------------------- lane and table
  {
    path = [ "**" "effectiveRuntimeRealization" "interfaces" "*" "backingRef" "lane" "tableId" ];
    profile = "full";
    shape = "number";
    required = false;
    scope = "optional";
    why = "the policy table a lane publishes; a lane with policyRouting=none publishes none";
  }
  {
    path = [ "**" "effectiveRuntimeRealization" "interfaces" "*" "policyRoutingAllocation" "tableId" ];
    profile = "full";
    shape = "number";
    required = false;
    why = "the table the rendered rule selects; it must equal the lane's published table";
  }
  {
    path = [ "**" "effectiveRuntimeRealization" "interfaces" "*" "routes" "*" "*" "dst" ];
    profile = "minimal";
    shape = "string";
    required = true;
    why = "the destination of a modelled route";
  }
  {
    path = [ "**" "effectiveRuntimeRealization" "interfaces" "*" "routes" "*" "*" "family" ];
    profile = "minimal";
    shape = "number";
    required = false;
    scope = "optional";
    why = "route family when the producer states it; the renderer must not fall back to `hasInfix \":\"`";
  }

  # ------------------------------------------ the firewall rule set (full profile)
  {
    path = [ "**" "canonicalFirewallRules" ];
    profile = "full";
    shape = "array";
    required = true;
    verified = "tests/FS-310-HDS-040-SDS-010-SMS-101-renderer-neutral-plan.sh (G1: survives realize + view; runtimeAddressSets)";
    why = "THE FIREWALL RULE SET, one entry per target that needs a firewall, published by CPM (`src/cpm/canonical-firewall-rules.nix`). The renderer maps the model pairs into nft text and fails the render with FS-310-HDS-010-SDS-010-SMS-110 rather than build policy. `required = true` is the gate that stops the renderer-side construction coming back.";
  }
  {
    path = [ "**" "canonicalFirewallRules" "*" "target" ];
    profile = "full";
    shape = "string";
    required = true;
    why = "the entry states the runtime target it belongs to, using the identity canonicalRoutes/canonicalPolicyRules publish, so a renderer slices the rule set by the key it already slices routes by";
  }
  {
    path = [ "**" "canonicalFirewallRules" "*" "forwardPairs" ];
    profile = "full";
    shape = "array";
    required = true;
    why = "the admitted traffic the target forwards: interface pair, action, matches, source scope, connection state -- the model words, not nft syntax";
  }
  {
    path = [ "**" "canonicalFirewallRules" "*" "inputPairs" ];
    profile = "full";
    shape = "array";
    required = true;
    why = "the admitted traffic that terminates on the target (a client reaching its resolver); an input pair carries no egress interface, which is how the two chains are told apart";
  }
  {
    path = [ "**" "canonicalFirewallRules" "*" "forwardPairs" "*" "iifname" ];
    profile = "full";
    shape = "string";
    required = true;
    why = "the ingress interface the pair names, in the model's own name space (`runtimeIfName` / `renderedIfName`); the renderer resolves it through the interface aliases the bundle publishes and emits the name the target realized, because FS-320 lets the renderer derive a valid runtime name (`clients` -> `clie` on the neon container). A token that names no interface of the target is a fail-closed diagnostic, never an emitted rule";
  }
  {
    path = [ "**" "canonicalFirewallRules" "*" "forwardPairs" "*" "action" ];
    profile = "full";
    shape = "string";
    required = true;
    why = "accept or drop, from the model relation verdict -- a renderer that chose it would be deciding policy";
  }
  {
    path = [ "**" "canonicalFirewallRules" "*" "natInterfaces4" ];
    profile = "full";
    shape = "array";
    required = true;
    why = "the surfaces masquerade out of; empty is a statement (no NAT), not a missing fact";
  }
  {
    path = [ "**" "canonicalFirewallRules" "*" "nat4SourcePrefixes" ];
    profile = "full";
    shape = "array";
    required = true;
    why = "the source scope the masquerade applies to, so a renderer never broadens it to every source";
  }
  {
    path = [ "**" "canonicalFirewallRules" "*" "runtimeAddressSets" ];
    profile = "full";
    shape = "object";
    required = true;
    why = "a rule whose address is learned at runtime names an nft set here instead of carrying an address; explicitly empty when no modelled rule needs one";
  }

  # ------------------------------------------------ the policy plan (full profile)
  {
    path = [ "**" "canonicalPolicyRules" ];
    profile = "full";
    shape = "array";
    required = true;
    verified = "tests/FS-310-HDS-040-SDS-010-SMS-101-renderer-neutral-plan.sh (G1: survives realize + view)";
    why = "THE POLICY PLAN: the ordered ip-rule set per target, published by CPM (`src/cpm/canonical-policy-rules.nix`) and projected unchanged. A target that carries policy scope (an allocation table or a lane table) must receive one; the renderer maps it one-to-one into `[RoutingPolicyRule]` and fails closed with FS-310-HDS-040-SDS-010-SMS-101 rather than construct rules. `required = true` is the gate that stops the renderer-side construction coming back.";
  }
  {
    path = [ "**" "canonicalPolicyRules" "*" "target" ];
    profile = "full";
    shape = "string";
    required = true;
    why = "a rule states the runtime target it belongs to, using the same identity `canonicalRoutes`/`canonicalRuntimeTargets` publish, so a renderer slices the plan by the key it already slices routes by";
  }
  {
    path = [ "**" "canonicalPolicyRules" "*" "priority" ];
    profile = "full";
    shape = "number";
    required = true;
    why = "the rule's ordering, assigned by the model from the interface's policyRoutingAllocation; a renderer that picked one would be choosing policy precedence";
  }
  {
    path = [ "**" "canonicalPolicyRules" "*" "table" ];
    profile = "full";
    shape = "number";
    required = true;
    why = "the table the rule selects (254 for the main-table suppress), never elected by the renderer";
  }
  {
    path = [ "**" "canonicalPolicyRules" "*" "iif" ];
    profile = "full";
    shape = "string";
    required = true;
    why = "the ingress interface the rule applies to, in the model's own name space (`runtimeIfName` / `renderedIfName`, e.g. `clients`). It is not the kernel name: FS-320 lets the renderer derive a deterministic valid runtime name when the target cannot carry the desired one, so the renderer resolves this to the modelled interface and spells `[RoutingPolicyRule] IncomingInterface=` with the name it realized. A name that matches no interface of the target is a fail-closed diagnostic";
  }
  {
    path = [ "**" "canonicalPolicyRules" "*" "from" ];
    profile = "full";
    shape = "string";
    required = false;
    scope = "optional";
    why = "the source scope the rule selects on, when the model published one; an unscoped table-select correctly states none";
  }
  {
    path = [ "**" "canonicalPolicyRules" "*" "family" ];
    profile = "full";
    shape = "number";
    required = false;
    scope = "optional";
    why = "the address family when the model stated one (4/6); absent means both, and the renderer must not read it out of the address text";
  }
  {
    path = [ "**" "canonicalPolicyRules" "*" "suppressPrefixLength" ];
    profile = "full";
    shape = "number";
    required = false;
    scope = "optional";
    why = "the main-table suppress (0): without it a main-table route is a bypass around the policy table the same ingress selects";
  }

  # --------------------------------------- policy routing on a real host (VRFs)
  {
    path = [ "**" "effectiveRuntimeRealization" "interfaces" "*" "backingRef" "lane" "policyRoutingFamilyTable" ];
    profile = "full";
    shape = "object";
    required = false;
    scope = "optional";
    why = "the per-family table a lane selects; the NixOS renderer places the interface in that table/VRF and must not invent one";
  }

  # ------------------------------------------------------- platform binding (NICs)
  {
    path = [ "**" "categories" "deployment" "vmTargets" "*" "nics" ];
    shape = "array";
    required = false;
    scope = "binding";
    why = "the explicit guest-NIC set (FS-982-HDS-010-SDS-010-SMS-130); absent for container-hosted targets";
  }
  {
    path = [ "**" "categories" "deployment" "vmTargets" "*" "nics" "*" "hostAdapter" ];
    shape = "string";
    required = false;
    scope = "binding";
    why = "the host tap name; required by the realization layer for a vhost NIC, never composed by the renderer";
  }
  # DELIBERATELY NOT A CONTRACT ENTRY: the QEMU netdev `id=`.
  #
  # It was one (`containerAdapter`), and that was wrong: the id has to be unique
  # only inside one argument list, no host or model names it, and requiring it
  # would make a QEMU-only concept part of a contract the NixOS renderer must also
  # satisfy. A NixOS host that wants policy routing needs the *VRF / routing table*
  # binding (`policyRoutingAllocation.tableId` and `backingRef.lane.tableId`, both
  # above), not a container adapter. The QEMU renderer derives its own token.
  {
    path = [ "**" "categories" "deployment" "vmTargets" "*" "nics" "*" "model" ];
    shape = "string";
    required = false;
    scope = "binding";
    why = "the device model; the renderer must not default it to virtio-net-pci";
  }
]
