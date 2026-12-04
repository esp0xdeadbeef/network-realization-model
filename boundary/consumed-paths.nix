# THE CONSUMED-PATH DECLARATION FOR network-realization-model.
#
# FS-172-HDS-020-SDS-010-SMS-010: "every canonical JSON pointer a repository reads
# is declared, and every declared pointer is actually read". The audit is
# `tests/FS-172-HDS-020-SDS-010-SMS-010-boundary-manifest.sh`; it fails while this
# list is empty.
#
# AUTHOR IT FROM THE FS ROWS THIS REPOSITORY IMPLEMENTS, NOT FROM WHAT THE CODE
# READS. A declaration copied out of the source is a description of the current
# implementation, which is exactly what the audit is supposed to constrain; adding
# a path to silence the audit is a lie about the boundary
# (FS-172-HDS-020-SDS-010-SMS-010 §Module Responsibilities).
#
# THE READER IS `lib/boundary/cpm-input.nix`. It is the one production reader of
# the scoped CPM output artifact (`control_plane_model`), which
# FS-161 Canonical Realization Authority Boundary names as this layer's input;
# CPM source remains forbidden by BND-NO-RAW-INPUT. The pointers below name the
# fields that reader copies, and `src/default.nix` projects the values from it.
#
# Entries are EXACT dotted pointers with the FS row that grants each one, e.g.
#
#   { pointer = "canonicalInterfaces.identity.name"; fs = "FS-310-HDS-040-SDS-010-SMS-100"; }
#
# A wildcard, a bracket, a prefix or a bare section name is not a declaration and
# fails as BOUNDARY_CONTRACT_WIDENED.
[
  # FS-161 Canonical Realization Authority Boundary: the scoped CPM output is
  # this layer's authorized input. Its `data` root is the modeled network
  # content realization republishes as `bundle.network.data`, and FS-167
  # Upstream Realization Coverage accounts for every in-scope path in it.
  {
    pointer = "control_plane_model.data";
    fs = "FS-161";
    why = "the scoped CPM network content; the bundle carries it as network.data and the coverage predicate accounts for every leaf";
  }

  # FS-310-HDS-040-SDS-010-SMS-100 Renderer Canonical-Only Consumption: the
  # canonical collections are the closed, published fact set a renderer maps.
  # Realization projects the producer's collections unchanged; it does not
  # synthesize a member or read the model to fill a gap.
  {
    pointer = "control_plane_model.canonicalForwarding";
    fs = "FS-310-HDS-040-SDS-010-SMS-100";
    why = "the published forwarding collection; projected onto the bundle for renderers";
  }
  {
    pointer = "control_plane_model.canonicalInterfaces";
    fs = "FS-310-HDS-040-SDS-010-SMS-100";
    why = "the published canonical interface identity collection; projected onto the bundle for renderers";
  }
  {
    pointer = "control_plane_model.canonicalOverlays";
    fs = "FS-310-HDS-040-SDS-010-SMS-100";
    why = "the published overlay collection; overlay material rides this record, not a per-provider collection";
  }
  {
    pointer = "control_plane_model.canonicalRoutes";
    fs = "FS-310-HDS-040-SDS-010-SMS-100";
    why = "the published route collection; destinations, tables and provenance for the rendered route set";
  }
  {
    pointer = "control_plane_model.canonicalRuntimeTargets";
    fs = "FS-310-HDS-040-SDS-010-SMS-100";
    why = "the published runtime-target collection; the structural view takes a site's targets from it when the site record carries none";
  }
  {
    pointer = "control_plane_model.canonicalSites";
    fs = "FS-310-HDS-040-SDS-010-SMS-100";
    why = "the published site collection; the structural view's data tree is built from canonicalSites.byEnterprise";
  }

  # FS-310-HDS-040-SDS-010-SMS-101 NixOS Renderer Canonical-Only Consumption:
  # the ordered policy plan and the firewall rule set (including the
  # runtime-deferred address sets) are modeled facts, so the producer may
  # publish them and this layer must project them instead of dropping them.
  {
    pointer = "control_plane_model.canonicalPolicyRules";
    fs = "FS-310-HDS-040-SDS-010-SMS-101";
    why = "the ordered policy rule plan; a rule set the model owns, not renderer construction";
  }
  {
    pointer = "control_plane_model.canonicalFirewallRules";
    fs = "FS-310-HDS-040-SDS-010-SMS-101";
    why = "the firewall rule set and its runtimeAddressSets deferral; a rule set the model owns, not renderer construction";
  }
]
