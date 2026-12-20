{
  description = "Luke's NixOS configurations";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    # nixnotdix (NixOS-WSL) runs entirely on unstable; the servers stay on
    # the stable channel above. No server may take anything from this input.
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    # nixnotdix only, so it follows unstable; master is the branch that
    # tracks nixos-unstable.
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    # The WSL integration module nixnotdix is built on.
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL/main";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    # Declarative partitioning, used by nixos-anywhere to install nixcraft.
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Packaged Minecraft servers + the services.minecraft-servers module.
    nix-minecraft = {
      url = "github:Infinidoge/nix-minecraft";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Secrets encrypted into this repo, decrypted at activation with each
    # host's SSH host key. Recipients live in .sops.yaml.
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, nixpkgs-unstable, home-manager, nixos-wsl, disko, nix-minecraft, sops-nix, ... }:
  let
    mkHostWith = channel: modules: channel.lib.nixosSystem {
      system = "x86_64-linux";
      inherit modules;
    };
    mkHost = mkHostWith nixpkgs;
  in {
    nixosConfigurations.nixvps = mkHost [
      sops-nix.nixosModules.sops
      ./hosts/nixvps/configuration.nix
    ];

    nixosConfigurations.calliope = mkHost [
      disko.nixosModules.disko
      nix-minecraft.nixosModules.minecraft-servers
      sops-nix.nixosModules.sops
      { nixpkgs.overlays = [ nix-minecraft.overlay ]; }
      ./hosts/calliope/configuration.nix
    ];

    nixosConfigurations.nixcraft = mkHost [
      disko.nixosModules.disko
      nix-minecraft.nixosModules.minecraft-servers
      sops-nix.nixosModules.sops
      { nixpkgs.overlays = [ nix-minecraft.overlay ]; }
      ./hosts/nixcraft/configuration.nix
    ];

    nixosConfigurations.nixnotdix = mkHostWith nixpkgs-unstable [
      nixos-wsl.nixosModules.default
      ./hosts/nixnotdix/configuration.nix
      home-manager.nixosModules.home-manager
      {
        home-manager.useGlobalPkgs = true;
        home-manager.useUserPackages = true;
        home-manager.users.luke = import ./hosts/nixnotdix/home.nix;
      }
    ];
  };
}
