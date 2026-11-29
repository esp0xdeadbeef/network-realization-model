{ model, schema }:

let
  input = import ../examples/cpm-result.nix;
  args = {
    inherit input;
    requestScope = {
      kind = "complete-artifact";
      identity = "fixture-complete-artifact";
    };
    rootLockIdentity = "fixture-root-lock";
    producerRevision = "fixture-realization-model";
  };
  candidate = model.makeCandidate args;
  rehash =
    value:
    let
      stripped = builtins.removeAttrs value [
        "bundleIdentity"
        "coverageIdentity"
      ];
      withCoverage = stripped // { coverageIdentity = schema.computeCoverageIdentity stripped; };
    in
    withCoverage // { bundleIdentity = schema.computeBundleIdentity withCoverage; };
  # The accounting is recomputed, so the only way to make a path genuinely
  # unaccounted is to declare invariants that cannot classify it.
  missingCoverage = rehash (
    candidate
    // {
      coverageInvariants = builtins.removeAttrs candidate.coverageInvariants [ "classification" ];
    }
  );
  duplicateCoverage = rehash (
    candidate
    // {
      upstreamCoverage =
        model.coverageRowsFor candidate ++ [ (builtins.head (model.coverageRowsFor candidate)) ];
    }
  );
  invented = rehash (
    candidate
    // {
      network.data = candidate.network.data // {
        inventedFirewallAllow = true;
      };
    }
  );
  # With the accounting derived from bundle network content, the injected fault
  # moves from a per-row field to the declared invariants that decide it.
  replaceFirstCoverage =
    transformation:
    rehash (
      candidate
      // {
        upstreamCoverage = [ (transformation (builtins.head (model.coverageRowsFor candidate))) ]
          ++ builtins.tail (model.coverageRowsFor candidate);
      }
    );
  badRule = rehash (
    candidate
    // {
      coverageInvariants = candidate.coverageInvariants // {
        transformationRule = "unknown-rule";
      };
    }
  );
  badProvenance = rehash (
    candidate
    // {
      coverageInvariants = builtins.removeAttrs candidate.coverageInvariants [ "transformationRule" ];
    }
  );
  # Destinations are derived from the source path, so an invalid destination is
  # produced by giving the bundle network content that lies outside the CPM
  # prefix the destination rule maps from.
  badDestination = rehash (
    candidate
    // {
      network.data = {
        outsideControlPlane = [ 1 ];
      }
      // candidate.network.data;
    }
  );
  # A canonical record the producer published with no GAMP accounting row: its
  # `canonicalPath` is not a leaf of `network.data`, so nothing upstream produced it.
  # FS-310-HDS-040-SDS-010-SMS-100: such a record is not a canonical object, and the
  # projection drops it instead of carrying it as an "orphan".
  incoherentInput = input // {
    control_plane_model = input.control_plane_model // {
      canonicalInterfaces = input.control_plane_model.canonicalInterfaces ++ [
        {
          canonicalPath = "/network/data/canonicalInterfaces/9999";
          identity.name = "record-with-no-accounting-row";
        }
      ];
    };
  };
  incoherentCandidate = model.makeCandidate (args // { input = incoherentInput; });
  incoherentRetained = builtins.any (
    record: (record.identity.name or "") == "record-with-no-accounting-row"
  ) (incoherentCandidate.canonical.canonicalInterfaces or [ ]);
  unsupportedRequired = rehash (
    candidate
    // {
      coverageInvariants = candidate.coverageInvariants // {
        classification = "rejected-unsupported";
      };
    }
  );
  protectedMaterial = rehash (
    candidate
    // {
      protectedReferences = [
        {
          reference = "/run/secrets/example";
          classification = "protected";
          value = "must-not-appear";
        }
      ];
    }
  );
  wrongSchema = rehash (candidate // { schemaRevision = "network-realization/unknown"; });
  scopeEscape = rehash (
    candidate
    // {
      requestScope = {
        kind = "source-prefixes";
        identity = "interfaces-only";
        sourcePrefixes = [ "/control_plane_model/data/example/site/runtimeTargets/router/interfaces" ];
      };
    }
  );
  released = model.realize args;
  bindingBase = {
    kind = schema.schema.platformBinding.kind;
    schemaRevision = schema.schema.platformBinding.revision;
    bundleIdentity = released.bundleIdentity;
    target = "nixos";
    requestScope = released.requestScope;
    categories = { };
    provenance = {
      producer = "fixture";
      producerRevision = "fixture";
    };
  };
  bindingWithIdentity = bindingBase // {
    bindingIdentity = schema.computeBindingIdentity bindingBase;
  };
  releasedBinding = bindingWithIdentity // {
    validation = schema.validatePlatformBinding bindingWithIdentity;
  };
in
{
  requiredAuthorityMissing = {
    expected = "NR_REQUIRED_AUTHORITY_MISSING: /artifactIdentity:";
    value = model.makeCandidate (
      args
      // {
        input = builtins.removeAttrs input [ "artifactIdentity" ];
      }
    );
  };
  authorityAmbiguous = {
    expected = "NR_AUTHORITY_AMBIGUOUS: /authorityConflicts:";
    value = model.validateProducerAccounting {
      input = input // {
        authorityConflicts = [
          {
            canonicalPath = "/network/data/data/example/site/runtimeTargets/router/interfaces/lan/mtu";
            sources = [
              "/a"
              "/b"
            ];
          }
        ];
      };
      inherit candidate;
    };
  };
  inventedSemantic = {
    expected = "NR_REALIZATION_INVENTED_SEMANTIC: /network/data:";
    value = model.validateProducerAccounting {
      inherit input;
      candidate = invented;
    };
  };
  # A CPM path the bundle does not account for. FS-167 makes the accounting a
  # single declared invariant set over the artifact's own network content, so
  # there is no per-path row that could be missing: the fault is injected on the
  # source side (an extra CPM leaf the released bundle does not carry) and the
  # owning boundary is the content-authority check, which fails closed one layer
  # earlier with the diagnostic below.
  producerUnaccounted = {
    expected = "NR_REALIZATION_INVENTED_SEMANTIC: /network/data:";
    value = model.validateProducerAccounting {
      input = input // {
        control_plane_model = input.control_plane_model // {
          extraUnaccountedLeaf = "x";
        };
      };
      candidate = candidate;
    };
  };
  coverageMissing = {
    expected = "NR_COVERAGE_INVALID:";
    value = model.validateUpstreamCoverage {
      inherit input;
      candidate = missingCoverage;
    };
  };
  # Duplicate detection now lives where it can actually be observed: the
  # accounting is recomputed from bundle network content, so a duplicate is
  # caught by the schema's expanded-vs-recomputed comparison rather than by the
  # producer's recomputation.
  coverageDuplicate = {
    expected = "NR_COVERAGE_INVALID:";
    value = schema.validateBundle duplicateCoverage;
  };
  unknownRule = {
    expected = "NR_UPSTREAM_RULE_UNKNOWN:";
    value = model.validateUpstreamCoverage {
      inherit input;
      candidate = badRule;
    };
  };
  # Destinations are derived from the source path by a prefix rule, so a bundle
  # whose network content lies outside that prefix is caught by the
  # content-authority check: the released content no longer matches the CPM the
  # accounting is derived from, which is the same fault reported at its owner
  # instead of at a derived destination string.
  destinationInvalid = {
    expected = "NR_REALIZATION_INVENTED_SEMANTIC: /network/data:";
    value = model.validateUpstreamCoverage {
      inherit input;
      candidate = badDestination;
    };
  };
  # FS-310-HDS-040-SDS-010-SMS-100: no orphan canonical record is allowed, so one is
  # not REPORTED -- it is dropped at the projection, and the bundle it produced cannot
  # be told apart from a bundle the producer never published it into, except by its
  # length. The check fires with the sentinel below when the record is gone, and with a
  # different message when it survived, which is what makes it a check and not a
  # comment.
  incoherentCanonicalDropped = {
    expected = "INCOHERENT-CANONICAL-DROPPED:";
    value =
      if incoherentRetained then
        throw "INCOHERENT-CANONICAL-RETAINED: FS-310-HDS-040-SDS-010-SMS-100 violated -- a canonical record with no GAMP accounting row survived the projection"
      else
        throw "INCOHERENT-CANONICAL-DROPPED: FS-310-HDS-040-SDS-010-SMS-100: the canonical record with no accounting row is not carried in the bundle";
  };
  unsupportedRequirement = {
    expected = "NR_UNSUPPORTED_REQUIRED_SEMANTIC:";
    value = model.validateUpstreamCoverage {
      inherit input;
      candidate = unsupportedRequired;
    };
  };
  provenanceIncomplete = {
    expected = "NR_PROVENANCE_INCOMPLETE:";
    value = model.validateProducerAccounting {
      inherit input;
      candidate = badProvenance;
    };
  };
  protectedMaterial = {
    expected = "NR_PROTECTED_VALUE_EXPOSED:";
    value = model.release {
      inherit input;
      candidate = protectedMaterial;
    };
  };
  nondeterministic = {
    expected = "NR_NONDETERMINISTIC_BUNDLE: /bundleIdentity:";
    value = model.assertDeterministic {
      first = candidate;
      second = candidate // {
        bundleIdentity = "different";
      };
    };
  };
  scopeEscape = {
    expected = "NR_SCOPE_ESCAPE:";
    value = model.validateScope scopeEscape;
  };
  schemaValidationFailed = {
    expected = "NR_SCHEMA_VALIDATION_FAILED: /schemaRevision: NR_SCHEMA_UNKNOWN";
    value = model.release {
      inherit input;
      candidate = wrongSchema;
    };
  };
  rendererBundleUnvalidated = {
    expected = "NR_RENDERER_BUNDLE_UNVALIDATED: /validation:";
    value = model.validateRendererInput {
      bundle = builtins.removeAttrs released [ "validation" ];
      expectedTarget = "nixos";
    };
  };
  rendererBindingUnvalidated = {
    expected = "NR_PLATFORM_BINDING_UNVALIDATED: /validation:";
    value = model.validateRendererInput {
      bundle = released;
      platformBinding = bindingWithIdentity;
      expectedTarget = "nixos";
    };
  };
  rendererBindingTargetMismatch = {
    expected = "NR_PLATFORM_BINDING_TARGET_MISMATCH: /target:";
    value = model.validateRendererInput {
      bundle = released;
      platformBinding = releasedBinding;
      expectedTarget = "clab";
    };
  };

  # FS-310-HDS-040-SDS-010-SMS-100: the bundle projection filters the producer's
  # canonical collections through the schema's CLOSED list, so a collection the
  # producer publishes and the schema does not list is dropped silently, at
  # construction, from a bundle that still validates. Seeded here with a
  # collection the schema does not list (`canonicalOverlays`): the projection must
  # throw instead of producing a bundle that is missing published facts.
  canonicalCollectionDropped = {
    expected = "NR_CANONICAL_COLLECTION_DROPPED: /canonical/canonicalByteIndependenceProbe: FS-310-HDS-040-SDS-010-SMS-100:";
    value = model.makeCandidate {
      input = input // {
        control_plane_model = input.control_plane_model // {
          canonicalByteIndependenceProbe = [ ];
        };
      };
      inherit (args) requestScope rootLockIdentity producerRevision;
    };
  };
}
