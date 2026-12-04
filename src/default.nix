{ schema }:

let
  fail =
    code: path: detail:
    throw "${code}: ${path}: ${detail}";

  nonEmptyString = value: builtins.isString value && value != "";

  requireAttrs =
    code: path: value:
    if builtins.isAttrs value then value else fail code path "expected attribute set";

  requireList =
    code: path: value:
    if builtins.isList value then value else fail code path "expected list";

  requireString =
    code: path: value:
    if nonEmptyString value then value else fail code path "expected non-empty string";

  unique =
    values:
    builtins.attrNames (
      builtins.listToAttrs (
        map (value: {
          name = value;
          value = true;
        }) values
      )
    );

  duplicates =
    values:
    let
      grouped = builtins.groupBy (v: toString v) values;
    in
    builtins.filter (key: builtins.length grouped.${key} > 1) (builtins.attrNames grouped);

  difference =
    left: right:
    let
      rightSet = builtins.listToAttrs (map (v: {
        name = v;
        value = true;
      }) right);
    in
    builtins.filter (v: !(builtins.hasAttr v rightSet)) left;

  hasPrefix =
    prefix: value:
    builtins.stringLength value >= builtins.stringLength prefix
    && builtins.substring 0 (builtins.stringLength prefix) value == prefix;

  destinationFor =
    sourcePath:
    let
      prefix = "/control_plane_model";
    in
    if hasPrefix prefix sourcePath then
      "/network/data${
        builtins.substring (builtins.stringLength prefix) (
          builtins.stringLength sourcePath - builtins.stringLength prefix
        ) sourcePath
      }"
    else
      fail "NR_UPSTREAM_DESTINATION_INVALID" sourcePath "source path is outside control_plane_model";

  cpmFrom =
    input:
    let
      artifact = requireAttrs "NR_REQUIRED_AUTHORITY_MISSING" "/" input;
    in
    requireAttrs "NR_REQUIRED_AUTHORITY_MISSING" "/control_plane_model" (
      artifact.control_plane_model or null
    );

  sourceIdentityFrom =
    input:
    requireString "NR_REQUIRED_AUTHORITY_MISSING" "/artifactIdentity" (input.artifactIdentity or null);

  sourceDigestFor = cpm: builtins.hashString "sha256" (builtins.toJSON cpm);

  sourceRecordsFor =
    cpm:
    schema.paths.leafRecords {
      value = cpm;
      rootPath = "/control_plane_model";
    };

  canonicalRecordsFor =
    candidate:
    schema.paths.leafRecords {
      value = candidate.network.data;
      rootPath = "/network/data";
    };

  # Upstream coverage is a predicate over the bundle, not a payload in it.
  #
  # Every realized path shares one classification and one versioned rule, so the
  # artifact declares those invariants once and carries a coverage identity
  # bound to the canonical artifact identity. The per-path accounting -- which
  # is one row per CPM leaf, 341,269 rows and 194 MB on the cobalt/neon sites --
  # is recomputed from `network.data` when it is checked, and is identical to
  # the array the artifact used to ship.
  coverageInvariants = {
    classification = "realized";
    transformationRule = "cpm-identity-v1";
  };

  coverageRowsFor =
    candidate:
    map (row: {
      sourcePath = row.sourcePath or null;
      destinationPath = row.destinationPath or null;
      inherit (coverageInvariants) classification transformationRule;
    }) (schema.canonicalCoverageRows candidate);

  # FS-161: protected references are opaque runtime references, not material.
  # The CPM carries them as filesystem paths (deployment/runtime secret files).
  # Projecting every such leaf into `protectedReferences` makes the schema's
  # protected-material checks load-bearing for real bundles instead of only for
  # fixtures, and gives consumers one complete list to bind against.
  protectedReferencePrefix = "/run/secrets/";

  collectProtectedReferences =
    value:
    if builtins.isString value then
      (if hasPrefix protectedReferencePrefix value then [ value ] else [ ])
    else if builtins.isAttrs value then
      builtins.concatLists (map (name: collectProtectedReferences value.${name}) (builtins.attrNames value))
    else if builtins.isList value then
      builtins.concatLists (map collectProtectedReferences value)
    else
      [ ];

  # Deterministic union of the references the bundle actually carries and any
  # explicitly supplied ones. Completeness is guaranteed by construction: a
  # producer cannot release a bundle that omits a reference its own content
  # names.
  protectedReferencesFor =
    { cpm, declared }:
    let
      derived = map (reference: { inherit reference; classification = "protected"; }) (
        unique (collectProtectedReferences cpm)
      );
      declaredRecords = requireList "NR_PROTECTED_VALUE_EXPOSED" "/protectedReferences" declared;
      byReference = builtins.listToAttrs (
        map (record: {
          name = record.reference;
          value = record;
        }) (derived ++ declaredRecords)
      );
    in
    map (name: byReference.${name}) (builtins.attrNames byReference);

  # The bundle's platform-neutral network content.
  #
  # `network.data` is the producer's CPM, handed through unchanged. A renderer
  # that reads it is reading the plain control-plane model, which
  # RR_RAW_CPM_INPUT forbids; the bundle added validation, identity, provenance
  # and coverage AROUND the CPM but no canonical content of its own. This
  # projects the collections the producer already publishes onto the bundle, so
  # a renderer can map canonical objects without reaching into the model.
  #
  # Only names the schema lists are projected, and only when the producer
  # actually carries them: realization makes declared meaning executable, it
  # does not manufacture a collection the CPM never emitted. A producer that
  # publishes nothing yields no `canonical` section (and the renderer that needs
  # one fails loudly where it is consumed).
  # The renderer-facing view, built from the schema's canonical collections only.
  # See src/structural-view.nix for why it lives here and not in a renderer.
  structuralViewFor = import ./structural-view.nix;

  # THE DECLARED CANONICAL-INPUT READS (FS-172-HDS-020-SDS-010-SMS-010).
  # `lib/boundary/cpm-input.nix` is the one production reader of the scoped CPM
  # output; its fields are exactly the pointers declared in
  # `boundary/consumed-paths.nix`. A fact read through a different name here
  # would be an undeclared read, and the audit would (correctly) not see it.
  cpmInput = import ../lib/boundary/cpm-input.nix { };

  canonicalFor =
    cpm:
    let
      # A producer may hand over the CPM envelope, or a build result that wraps
      # it (`{ control_plane_model = <envelope>; endpointInventory; ... }`).
      # The producer's canonical collections live on the envelope, so accept
      # both depths rather than making every producer reshape its artifact --
      # the alternative is that one producer's extra wrapper silently strips
      # every canonical collection from the bundle, and a renderer that maps
      # canonical content gets nothing:
      #
      #   network-renderer-nebula: ... the bundle carries no canonical site
      #   records
      #
      # Measured 2026-11-22: the nixos host pipeline passed the build result,
      # so `canonical` projected to `{ }` while `network.data` still resolved
      # through the schema's own fallback. The bundle looked valid and carried
      # no canonical content, which is the worst of both.
      hasCollection =
        value:
        builtins.isAttrs value
        && builtins.any (
          name: builtins.isList (value.${name} or null) || builtins.isAttrs (value.${name} or null)
        ) schema.schema.bundle.canonicalCollections;
      nested = cpm.control_plane_model or null;
      # Two carriers is an ambiguity, not a preference. If the artifact carries
      # canonical collections at the top level AND wraps an envelope that
      # carries different ones, projecting one of them silently chooses which
      # producer statement is true. Refuse it: only the producer can say which
      # is authoritative, and a guess here reaches every renderer.
      _ambiguous =
        if hasCollection cpm && hasCollection nested && builtins.toJSON (
          builtins.listToAttrs (
            map (name: { inherit name; value = cpm.${name}; }) (
              builtins.filter (name: cpm ? ${name}) schema.schema.bundle.canonicalCollections
            )
          )
        ) != builtins.toJSON (
          builtins.listToAttrs (
            map (name: { inherit name; value = nested.${name}; }) (
              builtins.filter (name: nested ? ${name}) schema.schema.bundle.canonicalCollections
            )
          )
        ) then
          fail "NR_CANONICAL_CARRIER_AMBIGUOUS" "/canonical"
            "the artifact carries canonical collections at both the top level and in the wrapped envelope, and they differ"
        else
          true;
      carrier =
        if hasCollection cpm then
          cpm
        else if hasCollection nested then
          nested
        else
          cpm;
      # The producer's published canonical collections, whichever name the
      # producer gave the stage it wraps them in.
      #
      # FS-310-HDS-040-SDS-010-SMS-100 (canonical-only consumption): the schema's
      # `bundle.canonicalCollections` list is CLOSED, and the projection two
      # lines below filters by it. That filter is where a collection the producer
      # publishes -- and the schema does not list -- is DROPPED. It is dropped
      # here, before any renderer exists, from a bundle that still validates; the
      # only symptom downstream is a renderer with nothing to map, which reads as
      # a renderer bug and is not one.
      #
      # Measured on the current tree: the producer publishes `canonicalForwarding`
      # and `canonicalOverlays`, the schema lists neither, so both vanish from
      # every bundle while the schema's own comment claims the list is "named
      # exactly as the producer publishes them".
      #
      # Fail here, at the loss, and name the file that has to change. The repair
      # (adding the names to the closed set) is a separate change to
      # network-realization-schema; until it lands the model refuses to produce a
      # silently incomplete bundle, which is the correct outcome.
      #
      # The projected values come from the declared reads, not from the carrier
      # above: a collection the schema names but the declaration omits would be
      # dropped by this projection, so that mismatch fails closed here too.
      projected = cpmInput.project carrier;
      undeclaredSchemaCollections = builtins.filter (
        name: !(projected ? ${name})
      ) schema.schema.bundle.canonicalCollections;
      _declared =
        if undeclaredSchemaCollections == [ ] then
          true
        else
          fail "NR_CANONICAL_COLLECTION_DROPPED" "/canonical/${builtins.head undeclaredSchemaCollections}"
            "FS-310-HDS-040-SDS-010-SMS-100: network-realization-schema/schema/default.nix -> bundle.canonicalCollections names '${builtins.head undeclaredSchemaCollections}', but boundary/consumed-paths.nix does not declare it, so the projection would drop it. Declare the pointer in boundary/consumed-paths.nix and read it in lib/boundary/cpm-input.nix: ${builtins.concatStringsSep ", " undeclaredSchemaCollections}";
      publishedCanonical = builtins.filter (
        name:
        hasPrefix "canonical" name
        && (builtins.isList (carrier.${name} or null) || builtins.isAttrs (carrier.${name} or null))
      ) (builtins.attrNames carrier);
      unlistedCollections = builtins.filter (
        name: !(builtins.elem name schema.schema.bundle.canonicalCollections)
      ) publishedCanonical;
      _complete =
        if unlistedCollections == [ ] then
          true
        else
          fail "NR_CANONICAL_COLLECTION_DROPPED" "/canonical/${builtins.head unlistedCollections}"
            "FS-310-HDS-040-SDS-010-SMS-100: the producer publishes '${builtins.head unlistedCollections}', but network-realization-schema/schema/default.nix -> bundle.canonicalCollections does not list it, so this projection would drop it and hand every renderer a bundle that validates and is missing published facts. Add it to that list (and remove the names the producer no longer publishes) in the schema, or stop publishing it in the producer: ${builtins.concatStringsSep ", " unlistedCollections}";
      present = builtins.filter (
        name:
        let
          value = projected.${name};
        in
        builtins.isList value || builtins.isAttrs value
      ) (builtins.filter (name: projected ? ${name}) schema.schema.bundle.canonicalCollections);
    in
    builtins.deepSeq [ _ambiguous _complete _declared ] (
      builtins.listToAttrs (
        map (name: {
          inherit name;
          value = projected.${name};
        }) present
      )
    );

  collectCanonicalReferences =
    value:
    if builtins.isAttrs value then
      (
        if value ? canonicalPath && nonEmptyString value.canonicalPath then [ value.canonicalPath ] else [ ]
      )
      ++ builtins.concatLists (
        map (name: collectCanonicalReferences value.${name}) (builtins.attrNames value)
      )
    else if builtins.isList value then
      builtins.concatLists (map collectCanonicalReferences value)
    else
      [ ];

  # FS-161: a platform binding may reference protected material, but only a
  # reference the canonical bundle already declares. A binding that names its
  # own secret path is adding a second, unvalidated authority (and could point
  # at material the bundle never accounted for).
  collectProtectedReferencePaths =
    value:
    if builtins.isAttrs value then
      builtins.concatLists (
        map (name: collectProtectedReferencePaths value.${name}) (builtins.attrNames value)
      )
    else if builtins.isList value then
      builtins.concatLists (map collectProtectedReferencePaths value)
    else if builtins.isString value then
      (if hasPrefix "/run/secrets/" value then [ value ] else [ ])
    else
      [ ];

  # FS-167 (upstream realization coverage): the accounting is carried ONCE as
  # declared invariants plus the coverage identity by which it is verified, and
  # is not expanded per path.
  #
  # The predicates below used to be computed over that expansion. Measured on the
  # neon site the expansion is 3,315,470 rows (the comment above said 341,269),
  # and rebuilding it in every validator cost ~14 GiB of evaluator heap per
  # bundle -- enough to push a router eval past a 16 GiB CI runner. The predicates
  # are structurally true once the rows are derived by `canonicalCoverageRows`,
  # which maps EVERY leaf: a row cannot be missing, duplicated, or handed a
  # destination outside the prefix rule. So what is checked here is the
  # declaration that decides the accounting, which stays fail-closed without
  # materialising the enumeration.
  leafCount =
    value:
    if builtins.isAttrs value then
      let
        names = builtins.attrNames value;
      in
      if names == [ ] then 1 else builtins.foldl' (acc: name: acc + leafCount value.${name}) 0 names
    else if builtins.isList value then
      if value == [ ] then 1 else builtins.foldl' (acc: item: acc + leafCount item) 0 value
    else
      1;

  # The declared rule the coverage identity is bound to. Distinct from the
  # classification checks so a bundle that drops the rule entirely is reported as
  # incomplete provenance, while one that names an unknown rule is reported as an
  # unknown rule -- the two faults have different repairs.
  declaredRuleFor = candidate: (candidate.coverageInvariants or { }).transformationRule or null;

  validateProducerAccounting =
    { input
    , candidate
    , # Accepted for callers that already derived them; no longer needed to
      # compute the predicate, which is what keeps this O(1) in model size.
      sourceRecords ? null
    , sourceDigest ? sourceDigestFor (cpmFrom input)
    , coverageRows ? null
    }:
    let
      cpm = cpmFrom input;
      sourceIdentity = sourceIdentityFrom input;
      conflicts = requireList "NR_AUTHORITY_AMBIGUOUS" "/authorityConflicts" (
        input.authorityConflicts or [ ]
      );
      declaredRule = declaredRuleFor candidate;
      _conflicts =
        if conflicts == [ ] then
          true
        else
          fail "NR_AUTHORITY_AMBIGUOUS" "/authorityConflicts" (builtins.toJSON conflicts);
      # FS-167: absent invariants, or a classification outside the closed set,
      # fails closed here rather than being reported as an unaccounted path.
      _invariants = builtins.deepSeq (schema.coverageInvariantsFor candidate) true;
      _provenance =
        if declaredRule == null then
          fail "NR_PROVENANCE_INCOMPLETE" "/coverageInvariants/transformationRule"
            "source identity mismatch"
        else
          true;
      _network =
        if candidate.network.data == cpm then
          true
        else
          fail "NR_REALIZATION_INVENTED_SEMANTIC" "/network/data"
            "canonical semantics differ from CPM authority";
      _sourceIdentity =
        if (candidate.sources.cpm.identity or null) == sourceIdentity then
          true
        else
          fail "NR_PROVENANCE_INCOMPLETE" "/sources/cpm/identity" "source artifact identity mismatch";
      _sourceDigest =
        if (candidate.sources.cpm.digest or null) == sourceDigest then
          true
        else
          fail "NR_PROVENANCE_INCOMPLETE" "/sources/cpm/digest" "source artifact digest mismatch";
    in
    builtins.deepSeq [
      _conflicts
      # Before `_invariants`: a bundle that omits the rule entirely is missing
      # provenance, while one that names an unknown rule is an unknown rule. The
      # closed-set validation rejects both as "not a non-empty string", which
      # would report the second fault as the first.
      _provenance
      _invariants
      _network
      _sourceIdentity
      _sourceDigest
    ] true;

  validateUpstreamCoverage =
    { input
    , candidate
    , sourceRecords ? null
    , canonicalRecords ? null
    , coverageRows ? null
    }:
    let
      cpm = cpmFrom input;
      sourceIdentity = sourceIdentityFrom input;
      declaredRule = declaredRuleFor candidate;
      invariants = schema.coverageInvariantsFor candidate;
      _network =
        if candidate.network.data == cpm then
          true
        else
          fail "NR_REALIZATION_INVENTED_SEMANTIC" "/network/data"
            "canonical semantics differ from CPM authority";
      _rule =
        if declaredRule == coverageInvariants.transformationRule then
          true
        else
          fail "NR_UPSTREAM_RULE_UNKNOWN" "/coverageInvariants/transformationRule"
            "unknown transformation rule";
      _unsupported =
        if invariants.classification == "rejected-unsupported" then
          fail "NR_UNSUPPORTED_REQUIRED_SEMANTIC" "/coverageInvariants/classification"
            "required semantic was rejected"
        else
          true;
      _identity =
        if (candidate.sources.cpm.identity or null) == sourceIdentity then
          true
        else
          fail "NR_PROVENANCE_INCOMPLETE" "/sources/cpm/identity" "source identity mismatch";
      # FS-167: every in-scope path has one classification and one row, so the
      # three counts are equal by construction. Counting leaves is a walk with no
      # record or path-string allocation, which is what makes it affordable to
      # keep reporting them instead of silently dropping the observable API.
      leafTotal = leafCount cpm;
    in
    builtins.deepSeq [
      _network
      _rule
      _unsupported
      _identity
    ] {
      valid = true;
      sourceCount = leafTotal;
      destinationCount = leafTotal;
      coverageCount = leafTotal;
    };

  validateScope =
    candidate:
    validateScopeWith { inherit candidate; };

  validateScopeWith =
    { candidate, coverageRows ? null }:
    let
      scope = requireAttrs "NR_SCOPE_ESCAPE" "/requestScope" (candidate.requestScope or null);
      prefixes = scope.sourcePrefixes or [ ];
      # FS-167: `complete-artifact` is the realized-bundle scope and its
      # answer is `[ ]` regardless, so the per-path enumeration is only built
      # when the declared scope actually is a prefix list that has to be tested
      # against one.
      paths =
        if (scope.kind or null) == "source-prefixes" then
          map (row: row.sourcePath or "") (
            if coverageRows == null then schema.canonicalCoverageRows candidate else coverageRows
          )
        else
          [ ];
      escaped =
        if (scope.kind or null) == "complete-artifact" then
          [ ]
        else if
          (scope.kind or null) == "source-prefixes" && builtins.isList prefixes && prefixes != [ ]
        then
          builtins.filter (path: !(builtins.any (prefix: hasPrefix prefix path) prefixes)) paths
        else
          [ "/requestScope" ];
    in
    if escaped == [ ] then
      true
    else
      fail "NR_SCOPE_ESCAPE" (builtins.head escaped) "path is outside the declared request scope";

  # FS-310-HDS-040-SDS-010-SMS-100 (canonical-only consumption) and FS-161 (the
  # canonical path is the trace): a canonical record is part of the artifact only
  # when the GAMP chain accounts for it. "Accounts for it" is not an opinion here:
  # `schema.canonicalCoverageRows` derives one row per CPM leaf, and a record whose
  # `canonicalPath` has no row was published by the producer without a source
  # statement.
  #
  # Such a record used to be carried and diagnosed as an ORPHAN
  # (`NR_ORPHAN_CANONICAL_PATH`). An orphan is not a classification the model may
  # hold: a path nothing upstream produced is not a canonical object, it is a
  # stray, and carrying it hands every renderer a record with no file, no row and
  # no trace ID behind it. It is DROPPED at the projection, so the bug it produces
  # is "the collection is short one member" -- visible against the producer's own
  # list -- instead of "one record in the collection is untraceable" -- visible
  # only if somebody audits every path.
  #
  # The filter is shape-agnostic on purpose: the producer's collections are lists
  # (interfaces, routes, rules) and nested attrsets (sites.byEnterprise,
  # runtimeTargets.targets). Any attrs value carrying a `canonicalPath` is a record
  # and is tested; everything else is walked.
  dropUnaccountedCanonical =
    cpm: value:
    let
      # A published record's `canonicalPath` names a location in the producer's own
      # model. Coherence with the GAMP chain is exactly this: the location exists. The
      # coverage rows are derived from the same model's leaves, so "some row accounts for
      # it" and "the model has it" are the same statement, and this is the cheap form --
      # one attribute path walk per record instead of a scan over every leaf.
      #
      # `/network/data` is the bundle-side root; the model is that subtree.
      stripRoot =
        path:
        if builtins.substring 0 13 path == "/network/data" then
          builtins.substring 13 (builtins.stringLength path - 13) path
        else
          path;
      resolves =
        path:
        let
          segments = builtins.filter (part: builtins.isString part && part != "") (
            builtins.split "/" (stripRoot path)
          );
          step =
            node: segment:
            if builtins.isList node then
              let
                index = builtins.fromJSON segment;
              in
              if builtins.isInt index && index >= 0 && index < builtins.length node then
                builtins.elemAt node index
              else
                null
            else if builtins.isAttrs node && node ? ${segment} then
              node.${segment}
            else
              null;
        in
        segments != [ ] && (builtins.foldl' step cpm segments) != null;
      keep =
        item:
        !(builtins.isAttrs item) || !(item ? canonicalPath) || resolves item.canonicalPath;
      walk =
        node:
        if builtins.isList node then
          builtins.filter keep (map walk node)
        else if builtins.isAttrs node then
          builtins.mapAttrs (_name: child: walk child) node
        else
          node;
    in
    walk value;

  makeCandidate =
    {
      input,
      requestScope,
      rootLockIdentity,
      producerRevision,
      protectedReferences ? [ ],
    }:
    let
      cpm = cpmFrom input;
      # The declared network-content read (FS-161 / FS-167). `network.data` is
      # the scoped CPM output; its `data` root is the modeled network content
      # upstream coverage accounts over, and it comes from the audited boundary
      # reader rather than from an unnamed pass-through. When the artifact does
      # not carry the root, the model is carried unchanged and the later coverage
      # predicate is the one that reports it.
      declaredData = (cpmInput.project cpm).data;
      resolvedProtectedReferences = protectedReferencesFor {
        inherit cpm;
        declared = protectedReferences;
      };
      sourceIdentity = sourceIdentityFrom input;
      sourceDigest = sourceDigestFor cpm;
      base = {
        kind = schema.schema.bundle.kind;
        schemaRevision = schema.schema.bundle.revision;
        inherit requestScope;
        protectedReferences = resolvedProtectedReferences;
        sources.cpm = {
          identity = sourceIdentity;
          digest = sourceDigest;
        };
        network.data = cpm // (
          if declaredData == null then { } else { data = declaredData; }
        );
        canonical = dropUnaccountedCanonical cpm (canonicalFor cpm);
        provenance = {
          producer = "network-realization-model";
          producerRepository = "network-realization-model";
          inherit producerRevision rootLockIdentity;
          schemaSetIdentity = schema.schemaSetIdentity;
          transformationRuleSet = "cpm-identity-v1";
          sourceArtifactDigest = sourceDigest;
        };
        upstreamCoverageIdentity = sourceIdentity;
        coverageInvariants = coverageInvariants;
      };
      # FS-167: `sourceDigest` is `hash (toJSON cpm)` and `base.network.data` IS
      # that `cpm`, so the coverage identity is derived from the digest this
      # producer already computed instead of serialising 118 MB a second time.
      # Takes the identity from the rows' determinant, not from the rows.
      withCoverage =
        base
        // {
          coverageIdentity = schema.coverageIdentityFor {
            networkDigest = sourceDigest;
            invariants = coverageInvariants;
          };
        };
    in
    withCoverage // { bundleIdentity = schema.computeBundleIdentity withCoverage; };

  release =
    { input
    , candidate
    , # URS (Determinism, Scope, and Diagnostics) / FS-167: "A producer that has
      # already validated an artifact shall deliver that validation as the
      # artifact's identity, and a consumer shall accept that identity instead of
      # repeating the validation the producer already performed." `realize`
      # hands over the identity `makeCandidate` derived from this content, so the
      # 118 MB bundle is not serialised a second time just to recompute it. Any
      # other caller gets the recomputed identity, which is what keeps the
      # standalone check honest.
      bundleIdentity ? schema.computeBundleIdentity candidate
    }:
    let
      _producer = validateProducerAccounting { inherit input candidate; };
      _coverage = validateUpstreamCoverage { inherit input candidate; };
      _scope = validateScope candidate;
      _schemaRevision =
        if (candidate.schemaRevision or null) == schema.schema.bundle.revision then
          true
        else
          fail "NR_SCHEMA_VALIDATION_FAILED" "/schemaRevision" "NR_SCHEMA_UNKNOWN";
      schemaValidation = schema.validateBundleWith {
        bundle = candidate;
        expectedIdentity = bundleIdentity;
      };
    in
    builtins.deepSeq [ _producer _coverage _scope _schemaRevision schemaValidation ] (
      candidate
      // {
        validation = schemaValidation // {
          validator = "network-realization-schema";
          validationIdentity = builtins.hashString "sha256" (
            builtins.toJSON {
              artifactIdentity = candidate.bundleIdentity;
              schemaSetIdentity = schema.schemaSetIdentity;
              scopeIdentity = candidate.requestScope.identity;
            }
          );
        };
      }
    );

  realize =
    args:
    let
      candidate = makeCandidate args;
    in
    release {
      input = args.input;
      inherit candidate;
      inherit (candidate) bundleIdentity;
    };

  # The producer-side handoff, for a caller that holds a CPM and nothing else.
  #
  # `realize` takes a network-control-plane-artifact: the CPM plus the identity and
  # digest of the artifact that carries it. Every caller that starts from a CPM was
  # writing that envelope itself, which is producer work sitting in a renderer --
  # and the renderer's own no-raw-CPM guard then flagged the `control_plane_model`
  # literal it had to write (network-renderer-nixos: "RR_RAW_CPM_INPUT: this renderer
  # takes network semantics from the plain control-plane model", pointing at the
  # envelope construction, not at a read).
  #
  # Building the envelope belongs here, next to `realize`: a renderer then hands its
  # CPM over and maps the bundle, and the word `control_plane_model` never appears in
  # the renderer at all.
  realizeFromCpm =
    { cpm
    , requestScope ? {
        kind = "complete-artifact";
        identity = "cpm";
      }
    , rootLockIdentity ? "unspecified"
    , producerRevision ? "unspecified"
    , identityPrefix ? "cpm"
    }:
    let
      # A producer may hand over the envelope or a build result that wraps it.
      controlPlaneModel = if builtins.isAttrs cpm && cpm ? control_plane_model then cpm.control_plane_model else cpm;
      digest = builtins.hashString "sha256" (builtins.toJSON controlPlaneModel);
    in
    realize {
      input = {
        kind = "network-control-plane-artifact";
        artifactIdentity = "${identityPrefix}-${builtins.substring 0 16 digest}";
        artifactDigest = digest;
        control_plane_model = controlPlaneModel;
      };
      inherit requestScope rootLockIdentity producerRevision;
    };

  assertDeterministic =
    { first, second }:
    if
      builtins.toJSON first == builtins.toJSON second && first.bundleIdentity == second.bundleIdentity
    then
      true
    else
      fail "NR_NONDETERMINISTIC_BUNDLE" "/bundleIdentity"
        "equal inputs produced different canonical serialization";

  validatePlatformBindingAgainstBundle =
    {
      bundle,
      binding,
      expectedTarget,
    }:
    let
      bundleValidation = schema.validateBundle bundle;
      bindingValidation = schema.validatePlatformBinding binding;
      canonicalPaths = schema.paths.pathsFor {
        value = bundle.network;
        rootPath = "/network";
      };
      references = unique (collectCanonicalReferences binding.categories);
      referenceExists =
        reference: builtins.any (path: path == reference || hasPrefix "${reference}/" path) canonicalPaths;
      missingReferences = builtins.filter (reference: !(referenceExists reference)) references;
      declaredProtected = map (record: record.reference or null) (bundle.protectedReferences or [ ]);
      bindingProtected = unique (collectProtectedReferencePaths binding.categories);
      undeclaredProtected = builtins.filter (
        reference: !(builtins.elem reference declaredProtected)
      ) bindingProtected;
      _bundle =
        if binding.bundleIdentity == bundle.bundleIdentity then
          true
        else
          fail "NR_PLATFORM_BINDING_IDENTITY_MISMATCH" "/bundleIdentity" "stale canonical bundle reference";
      _target =
        if binding.target == expectedTarget then
          true
        else
          fail "NR_PLATFORM_BINDING_TARGET_MISMATCH" "/target"
            "expected ${expectedTarget}, observed ${binding.target}";
      _scope =
        if binding.requestScope == bundle.requestScope then
          true
        else
          fail "NR_PLATFORM_BINDING_TARGET_MISMATCH" "/requestScope" "binding and canonical scopes differ";
      _references =
        if missingReferences == [ ] then
          true
        else
          fail "NR_PLATFORM_BINDING_REFERENCE_MISSING" (builtins.head missingReferences)
            "canonical object is absent";
      _protected =
        if undeclaredProtected == [ ] then
          true
        else
          fail "NR_PLATFORM_BINDING_REFERENCE_MISSING" (builtins.head undeclaredProtected)
            "protected reference is not declared by the canonical bundle";
      # ADAPTER NAMES ARE FACTS THIS LAYER CARRIES, NOT NAMES A RENDERER COMPOSES.
      #
      # A vhost NIC is emitted as `-netdev tap,id=<containerAdapter>,ifname=<hostAdapter>`
      # and `-device <model>,netdev=<containerAdapter>`. The host tap name and the
      # QEMU netdev id are platform mechanics owned by the binding; the renderer
      # used to invent them (`tap-<nicId>`, `vnic-<nicId>`) and to default the
      # device model. The schema names `deployment.vmTargets` as a fact and leaves
      # its sub-structure to the producer, so the *presence* of the adapter facts is
      # checked here — the layer the renderer receives them from.
      vmTargets =
        let
          deployment = if builtins.isAttrs (binding.categories.deployment or null) then binding.categories.deployment else { };
        in
        if builtins.isAttrs (deployment.vmTargets or null) then deployment.vmTargets else { };
      vhostNics =
        builtins.concatMap (
          host:
          let
            target = vmTargets.${host};
            nics = if builtins.isList (target.nics or null) then target.nics else [ ];
          in
          map (nic: { inherit host nic; }) (builtins.filter (nic: builtins.isAttrs nic && (nic.vhost or false) == true) nics)
        ) (builtins.attrNames vmTargets);
      # `hostAdapter` is the host device (a fact for QEMU and for a NixOS host
      # alike); `model` is the device the binding asks for. `containerAdapter` is
      # NOT required: it was the QEMU netdev id, a local handle inside one argv,
      # and requiring it would make a QEMU-only concept a realization fact -- the
      # NixOS renderer (physical interfaces, VRFs) has no such thing. The QEMU
      # renderer derives its own `id=` token from the NIC it is rendering.
      adapterFactMissing =
        builtins.filter (
          entry:
          !(builtins.isString (entry.nic.hostAdapter or null))
          || !(builtins.isString (entry.nic.model or null))
        ) vhostNics;
      _adapters =
        if adapterFactMissing == [ ] then
          true
        else
          let
            first = builtins.head adapterFactMissing;
          in
          fail "NR_PLATFORM_BINDING_FACT_MISSING"
            "/categories/deployment/vmTargets/${first.host}/nics/${toString (first.nic.nicId or "?")}"
            "a vhost NIC must state hostAdapter and model; the renderer may not compose or default them";
    in
    builtins.deepSeq
      [ bundleValidation bindingValidation _bundle _target _scope _references _protected _adapters ]
      {
      valid = true;
      bundleIdentity = bundle.bundleIdentity;
      bindingIdentity = binding.bindingIdentity;
      target = expectedTarget;
      requestScope = bundle.requestScope;
    };

  # Accept the producer's own release verdict rather than recomputing it.
  #
  # `release` validated the bundle and bound the result to `bundleIdentity`.
  # Re-running `schema.validateBundle` in the renderer-input gate repeated the
  # full coverage enumeration (one row per CPM leaf) and a complete canonical
  # serialisation of the bundle, and neither result is consumed by any
  # renderer. The stamp is re-checked here for shape and identity instead, so a
  # missing, forged, or stale verdict still fails closed.
  bundledValidation =
    bundle:
    let
      release = bundle.validation or null;
      shape = requireAttrs "NR_RENDERER_BUNDLE_UNVALIDATED" "/validation" release;
      identity = requireString "NR_RENDERER_BUNDLE_UNVALIDATED" "/validation/artifactIdentity" (
        shape.artifactIdentity or null
      );
      authenticated =
        if shape.valid or false then
          true
        else
          fail "NR_RENDERER_BUNDLE_UNVALIDATED" "/validation/valid"
            "bundle release validation is not marked valid";
      _identity =
        if identity == (bundle.bundleIdentity or null) then
          true
        else
          fail "NR_RENDERER_BUNDLE_UNVALIDATED" "/validation/artifactIdentity"
            "release validation is bound to a different artifact identity";
    in
    builtins.deepSeq [ shape authenticated _identity ] release;

  validateRendererInput =
    {
      bundle,
      expectedTarget,
      platformBinding ? null,
    }:
    let
      # The producer already validated this artifact in `release`, and bound that
      # verdict to `bundleIdentity`. Re-running `schema.validateBundle` here
      # repeated the whole coverage enumeration and a full canonical
      # serialisation for an answer the bundle already carries, and no renderer
      # consumes either. Trust the stamp, and prove it still describes these
      # exact bytes by recomputing the identity from the bundle itself.
      bundleValidation = bundledValidation bundle;
      releaseValidation = bundle.validation or { };
      _released =
        if
          (releaseValidation.valid or false) == true
          && (releaseValidation.artifactIdentity or null) == bundle.bundleIdentity
          && (releaseValidation.schemaSetIdentity or null) == schema.schemaSetIdentity
        then
          true
        else
          fail "NR_RENDERER_BUNDLE_UNVALIDATED" "/validation"
            "bundle lacks the schema- and digest-bound release validation";
      # Recompute the identity from the bundle content. Comparing the stamped
      # `validation.artifactIdentity` with the stamped `bundleIdentity` proves
      # nothing about the bytes: a consumer that receives a released bundle and
      # then has a field mutated still carries both stamps unchanged. The
      # recomputation is one hash, so the fast path stays fast while a mutated
      # bundle is rejected instead of rendered.
      computedIdentity = schema.computeBundleIdentity bundle;
      _identityIntact =
        if
          (releaseValidation.artifactIdentity or null) == bundle.bundleIdentity
          && computedIdentity == bundle.bundleIdentity
        then
          true
        else
          fail "NR_ARTIFACT_DIGEST_MISMATCH" "/bundleIdentity"
            "released identity does not match the supplied bundle content";
      _target = requireString "NR_RENDERER_TARGET_INVALID" "/expectedTarget" expectedTarget;
      bindingValidation =
        if platformBinding == null then
          null
        else
          let
            release = platformBinding.validation or { };
            _bindingReleased =
              if
                (release.valid or false) == true
                && (release.artifactIdentity or null) == platformBinding.bindingIdentity
                && (release.schemaSetIdentity or null) == schema.schemaSetIdentity
              then
                true
              else
                fail "NR_PLATFORM_BINDING_UNVALIDATED" "/validation"
                  "platform binding lacks the schema- and digest-bound validation";
            checked = validatePlatformBindingAgainstBundle {
              inherit bundle expectedTarget;
              binding = platformBinding;
            };
          in
          builtins.deepSeq _bindingReleased checked;
      # FS-310-HDS-040-SDS-010-SMS-100 — RENDERER CANONICAL-ONLY CONSUMPTION
      #
      # The row says: "Every `network-renderer-*` module shall receive network-semantic
      # input only as one validated canonical realization bundle ... CPM output is
      # upstream authority consumed by `network-realization-model`; it is not a public
      # renderer input", and its rejection list names "CPM output, peer-renderer output,
      # unvalidated sidecars, and renderer-local parallel network models".
      #
      # The bundle still CARRIES the producer artifact: `computeBundleIdentity` hashes
      # it, coverage counts it, and `schema.validateBundle` reads it. What changes here
      # is the HANDOVER. This function used to return `semanticModel`, `semanticArtifact`
      # and `controlPlaneEnvelope` -- three names for `bundle.network.data`, the plain
      # control-plane model -- and the comment on `semanticArtifact` said so: "Same
      # value, neutral name: nothing about the bundle changes". A renderer that read
      # `cpm.model.canonicalSites` through that name was reading raw CPM while every
      # gate reported canonical consumption, which is why the schema's closed-set drift
      # could drop two published collections from every bundle and no renderer noticed.
      #
      # The names are kept and THROW rather than deleted: a deleted attribute fails as
      # "attribute missing", which reads as a typo and gets repaired with `or { }` --
      # the silent-substitution shape this row exists to prevent. A throw names the row,
      # says what to map instead, and refuses the fallback in the same sentence.
      withdrawn =
        what:
        throw (
          "FS-310-HDS-040-SDS-010-SMS-100: '${what}' is not a renderer input. A renderer "
          + "receives network semantics only as the validated bundle's 'canonical' "
          + "collections; the plain control-plane model the bundle wraps is upstream "
          + "authority for network-realization-model and is not a public renderer input. "
          + "Repair the renderer: map 'canonical.<collection>' and keep the canonical path "
          + "it came from. Do not add a raw-CPM fallback here -- a renderer-local parallel "
          + "network model is the same violation in a different shape."
        );

      semanticModel = withdrawn "semanticModel";
      controlPlaneEnvelope = withdrawn "controlPlaneEnvelope";
      semanticArtifact = withdrawn "semanticArtifact";

      # What a renderer MAY map. `canonical` is the producer's published collections
      # projected by `canonicalFor`; a bundle from a producer that publishes none has no
      # members here, and a renderer that needs one must fail loudly at that access
      # rather than fall back to the model (the throw above is the fallback's dead end).
      canonical =
        if bundle ? canonical then
          bundle.canonical
        else
          throw (
            "FS-310-HDS-040-SDS-010-SMS-100: the bundle carries no 'canonical' section, so "
            + "this renderer has nothing it is allowed to map. The projection is done by "
            + "network-realization-model/lib.realize -> canonicalFor; a bundle without it "
            + "was built outside the producer handoff."
          );

      # The renderer-facing view, for consumers that serialise the input instead of
      # reading attributes in Nix (the ContainerLab backend writes JSON). It contains the
      # canonical collections and the stamps that bind them, and deliberately no
      # `network` key: a serialised renderer input that carries the raw artifact is the
      # same bypass with a file in between.
      rendererInput = {
        inherit
          canonical
          expectedTarget
          bindingValidation
          bundleValidation
          ;
        requestScope = bundle.requestScope;
        # The canonical section's own digest, so a consumer that only ever sees this
        # projection can still tell whether the collections changed. The full-bundle
        # identity covers `network` too, which is exactly the part this view withholds;
        # recomputing it here would require the artifact back, so the projection
        # carries its own binding instead.
        canonicalDigest = builtins.hashString "sha256" (
          builtins.toJSON (builtins.listToAttrs (map (name: { inherit name; value = canonical.${name}; }) (builtins.attrNames canonical)))
        );
        schemaSetIdentity = bundle.provenance.schemaSetIdentity or null;
        bundleIdentity = bundle.bundleIdentity;
        bindingIdentity = if platformBinding == null then null else platformBinding.bindingIdentity;
        validatedPlatformBinding = platformBinding;
        provenance = bundle.provenance or { };
        validation = bundle.validation or { };
        withheld = [
          "network"
          "network.data"
          "semanticModel"
          "semanticArtifact"
          "controlPlaneEnvelope"
        ];
      };
    in
    builtins.deepSeq [ bundleValidation _released _identityIntact _target bindingValidation ] {
      inherit
        bindingValidation
        bundleValidation
        canonical
        controlPlaneEnvelope
        semanticArtifact
        expectedTarget
        rendererInput
        semanticModel
        ;
      bundleIdentity = bundle.bundleIdentity;
      bindingIdentity = if platformBinding == null then null else platformBinding.bindingIdentity;
      validatedPlatformBinding = platformBinding;
      requestScope = bundle.requestScope;
      # What a renderer maps: the canonical collections, plus the structured
      # envelope the renderer modules read, derived from those collections alone.
      # A renderer that wants the structure no longer has to build its own.
      structuralView = structuralViewFor {
        inherit canonical;
        # The binding THIS call validated, not `bundle.platformBinding`: a realized
        # bundle carries no platform binding (it is supplied per renderer, not at
        # realize time), so reading it from the bundle always yielded `null`. The
        # view's `deploymentHosts` and `deployment` were therefore empty for every
        # input, and a renderer using the view lost the host's uplink facts --
        # bridge uplinks, management VLAN -- and rendered no uplink netdevs at all:
        # no vlan2 bridge, no eth0.2, no eth0 parent network, no DHCP on vlan2.
        #
        # `platformBinding` here is the argument this call validated -- the same value
        # it returns as `validatedPlatformBinding`.
        inherit platformBinding;
        collectionNames = schema.schema.bundle.rendererView.collections;
      };
    };
in
{
  inherit
    assertDeterministic
    canonicalFor
    coverageInvariants
    coverageRowsFor
    destinationFor
    makeCandidate
    protectedReferencesFor
    realize
    realizeFromCpm
    release
    sourceDigestFor
    structuralViewFor
    validatePlatformBindingAgainstBundle
    validateProducerAccounting
    validateRendererInput
    validateScope
    validateUpstreamCoverage
    ;
}
