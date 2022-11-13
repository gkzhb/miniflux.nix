{
  description = "An opinionated NixOS module for Miniflux.";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs, ... }@inputs:
    let
      system = "x86_64-linux";

      pkgs = import nixpkgs {
        inherit system;
      };
    in {
      devShell.x86_64-linux = pkgs.mkShell {
        packages = [ ];
      };

      nixosModules.minifluxng = { config, lib, pkgs, ... }:
        import ./modules/minifluxng { inherit config lib pkgs; };
    };
}
