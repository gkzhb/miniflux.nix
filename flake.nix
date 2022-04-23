{
  description = "An opinionated NixOS module for Miniflux.";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs, ... }: {
    nixosModules.minifluxng = { config, lib, pkgs, ... }:
      import ./modules/minifluxng { inherit config lib pkgs; };
  };
}
