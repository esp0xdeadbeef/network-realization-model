# THE CANONICAL-INPUT BOUNDARY FOR network-realization-model.
#
# FS-172-HDS-020-SDS-010-SMS-010: the consumed-path declaration is only a proof
# when one named place reads the canonical input, and that place is the subject
# of the audit. This module is the one production reader of the scoped CPM
# output this repository consumes; `boundary/consumed-paths.nix` declares
# exactly the fields copied below, and
# `tests/FS-172-HDS-020-SDS-010-SMS-010-boundary-manifest.sh` proves the two
# sets agree in both directions.
#
# FS-161 Canonical Realization Authority Boundary: `network-realization-model`
# is the normal producer of canonical realization bundles from scoped CPM
# output. The artifact's `control_plane_model` is that output, not CPM source
# (BND-NO-RAW-INPUT forbids parsing the source classes: intent, inventory,
# inventory-nixos, and CPM source), so reading it is the authorized input.
#
# FS-167 Upstream Realization Coverage: `data` is the modeled network content
# every in-scope path is accounted over, and the canonical collections are the
# published facts the bundle projects for renderers. FS-310-HDS-040-SDS-010-SMS-100
# is canonical-only renderer consumption; FS-310-HDS-040-SDS-010-SMS-101 names
# `canonicalPolicyRules` and `canonicalFirewallRules`.
#
# This module is a reader, not a default. It copies a field only when the
# artifact carries it and supplies no value for one that is absent: a missing
# required fact still fails in the layer that owns it (FS-172). A field the
# declaration does not name is not projected, so a later stage cannot read an
# undeclared canonical fact through this module.
{ }:

{
  # The canonical collections this layer projects, authored in
  # `boundary/consumed-paths.nix` from the FS rows above. `src/default.nix`
  # checks the schema's closed set against this list, so a collection the schema
  # names and this declaration omits is a visible failure rather than a silent
  # drop.
  collectionNames = [
    "canonicalForwarding"
    "canonicalInterfaces"
    "canonicalOverlays"
    "canonicalPolicyRules"
    "canonicalFirewallRules"
    "canonicalRoutes"
    "canonicalRuntimeTargets"
    "canonicalSites"
  ];

  # THE DECLARED READS. One access per pointer in the declaration; each is
  # spelled `control_plane_model.<field>` so the audit's read set and the
  # declaration are the same set. `or null` reports "not published", never a
  # default fact.
  project =
    control_plane_model:
    {
      # FS-161 / FS-167: the modeled network content realization republishes as
      # `bundle.network.data` and accounts for under upstream coverage.
      data = control_plane_model.data or null;

      # FS-310-HDS-040-SDS-010-SMS-100: the producer's published canonical
      # collections, projected onto the bundle for renderer consumption.
      canonicalForwarding = control_plane_model.canonicalForwarding or null;
      canonicalInterfaces = control_plane_model.canonicalInterfaces or null;
      canonicalOverlays = control_plane_model.canonicalOverlays or null;
      canonicalRoutes = control_plane_model.canonicalRoutes or null;
      canonicalRuntimeTargets = control_plane_model.canonicalRuntimeTargets or null;
      canonicalSites = control_plane_model.canonicalSites or null;

      # FS-310-HDS-040-SDS-010-SMS-101: the ordered policy plan and the firewall
      # rule set (including its runtime-deferred address sets) are modeled facts,
      # not renderer construction.
      canonicalPolicyRules = control_plane_model.canonicalPolicyRules or null;
      canonicalFirewallRules = control_plane_model.canonicalFirewallRules or null;
    };
}
