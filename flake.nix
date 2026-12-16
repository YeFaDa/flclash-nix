{
  description = "FlClash for NixOS — 带可用的 TUN（虚拟网卡）模式";

  inputs = {
    # 复用系统 nixpkgs：inputs.flclash-nix.inputs.nixpkgs.follows = "nixpkgs";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    { self, nixpkgs, flake-utils }:
    {
      overlays.default = final: prev: {
        flclash = final.callPackage ./pkgs/flclash/package.nix { };
        flclash-bin = final.callPackage ./pkgs/flclash-bin/package.nix { };
      };

      nixosModules.default = self.nixosModules.flclash;

      # 自带 overlay，programs.flclash.package 默认即本仓库的 flclash。
      nixosModules.flclash = {
        imports = [ ./modules/flclash.nix ];
        nixpkgs.overlays = [ self.overlays.default ];
      };
    }
    // flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = import nixpkgs {
          inherit system;
          overlays = [ self.overlays.default ];
        };
      in
      {
        packages = {
          flclash = pkgs.flclash;
          flclash-bin = pkgs.flclash-bin;
          flclashCore = pkgs.flclash.core;
          flclashHelper = pkgs.flclash.helper;
          flclashRustApi = pkgs.flclash.rustApi;
          default = pkgs.flclash;
        };
      }
    );
}
