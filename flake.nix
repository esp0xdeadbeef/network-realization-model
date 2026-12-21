{
  description = "Deterministic CPM to canonical network realization model";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    network-realization-schema.url = "github:esp0xdeadbeef/network-realization-schema";
    network-realization-schema.inputs.nixpkgs.follows = "nixpkgs";
    # The schema pins a producer for its own cross-repository audit tests. Point
    # those at the same revisions this repository already uses instead of
    # resolving a second copy: one producer per lock, or "what the schema was
    # tested against" and "what this bundle was realized from" drift apart
    # silently inside one lock file.
    network-realization-schema.inputs.network-control-plane-model.follows = "network-control-plane-model";
    network-realization-schema.inputs.network-labs.follows = "network-labs";

    # A producer, so the tests can realise a REAL CPM and not only the
    # hand-written one in examples/cpm-result.nix. This repository has no
    # dependency cycle to fear: network-control-plane-model depends on
    # network-forwarding-model and network-labs, neither of which depends on
    # this one. See the note at the top of examples/cpm-result.nix for what
    # went wrong while these inputs were absent.
    network-control-plane-model.url = "github:esp0xdeadbeef/network-control-plane-model";
    network-control-plane-model.inputs.nixpkgs.follows = "nixpkgs";
    network-control-plane-model.inputs.network-labs.follows = "network-labs";
    network-labs.url = "github:esp0xdeadbeef/network-labs";
    network-labs.inputs.nixpkgs.follows = "nixpkgs";
    # ONE COPY OF EACH MODEL IN THE GRAPH. network-labs depends on this
    # repository AND on the schema, so without these `follows` Nix cannot see
    # that the pair below is the same nodes as the root pair -- it forks a
    # duplicate snapshot of the whole graph instead. Measured in the
    # network-labs renderer matrix: the fork pinned
    # network-realization-schema@730ca4f, a revision no warm store carried, so
    # every test that evaluated this flake tried to DOWNLOAD it from GitHub and
    # died with "Could not resolve host" once the store was closed.
    network-labs.inputs.network-realization-model.follows = "";
    network-labs.inputs.network-realization-schema.follows = "network-realization-schema";
  };

  outputs =
    {
      self,
      nixpkgs,
      network-realization-schema,
      network-control-plane-model,
      network-labs,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = function: nixpkgs.lib.genAttrs systems function;
      schema = network-realization-schema.lib;
      model = import ./src/default.nix { inherit schema; };
      # A CPM compiled by the real producer from a network-labs example intent,
      # per system, so the validated bundle follows the same identity path a
      # peer renderer consumes.
      realRow = network-labs + "/examples/single-wan-uplink-static-egress";
      realCpmFor =
        system:
        network-control-plane-model.libBySystem.${system}.compileAndBuildFromPaths {
          inputPath = "${realRow}/intent.nix";
          inventoryPath = "${realRow}/inventory-nixos.nix";
        };
      realBundleFor =
        system:
        model.realize {
          input = {
            kind = "network-control-plane-artifact";
            artifactIdentity = "real-cpm-example";
            artifactDigest = builtins.hashString "sha256"
              (builtins.toJSON (realCpmFor system).control_plane_model);
            inherit ((realCpmFor system)) control_plane_model;
          };
          requestScope = {
            kind = "complete-artifact";
            identity = "real-lab-host";
          };
          rootLockIdentity = "network-realization-model-flake-lock";
          producerRevision = network-control-plane-model.rev or "network-control-plane-model";
        };
    in
    {

      # THE ENVIRONMENT THE TESTS NEED, DECLARED IN THE REPO-ROOT FLAKE.
      #
      # Every suite here shells out to nix, jq and git, and some use rg, ssh and
      # python3. Until this existed those came from the runner image plus ad-hoc
      # `curl`s in the workflow, so the environment was implicit: no derivation
      # described it, nothing could cache it coherently, and each job re-fetched the
      # same bytes.
      #
      # `nix develop` and `nix build .#devShells.<sys>.default` are the two consumers.
      # CI reads the PATH that `nix print-dev-env` reports and exports it, so the tools
      # a test runs are the ones declared here and nothing is installed outside it.
      #
      # Deliberately no `pkgs.nix`: CI installs its own Nix, and two versions evaluate
      # the same flake to different derivations -- which silently breaks every cache.
      devShells = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          default = pkgs.mkShell {
            name = "network-tests";
            packages = [
              pkgs.git
              pkgs.jq
              pkgs.openssh
              pkgs.python3
              pkgs.ripgrep
              pkgs.zstd
            ];
          };
        }
      );

      lib = model;

      packages = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
          bundle = model.realize {
            input = import ./examples/cpm-result.nix;
            requestScope = {
              kind = "complete-artifact";
              identity = "fixture-complete-artifact";
            };
            rootLockIdentity = "fixture-root-lock";
            producerRevision = "fixture-realization-model";
          };
          artifact = pkgs.writeText "network-realization-bundle.json" (builtins.toJSON bundle);

          # The bundle realized from a CPM the real producer compiled (see
          # `realBundleFor`). Kept separate from `example-bundle`, which wraps
          # the hand-written fixture in examples/cpm-result.nix.
          realBundleArtifact = pkgs.writeText "network-realization-real-bundle.json"
            (builtins.toJSON (realBundleFor system));
        in
        {
          default = artifact;
          example-bundle = artifact;
          real-bundle = realBundleArtifact;
        }
      );

      formatter = forAllSystems (system: (import nixpkgs { inherit system; }).nixfmt-tree);
    };
}
