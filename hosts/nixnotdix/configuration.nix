{ pkgs, ... }:

# nixnotdix is NixOS-WSL on the Windows desktop. The bare-metal Sway/NVIDIA
# config it used to be lives on the `nixnotdix-desktop` branch.
# Options: https://github.com/nix-community/NixOS-WSL

{
  imports = [
    ../../common
  ];

  # ===== System =====

  wsl.enable = true;
  wsl.defaultUser = "luke";
  # WSL regenerates /etc/hosts by default, which silently drops
  # networking.hosts (calliope below) and leaves mount.nfs unable to resolve
  # it. The Windows hosts file it would copy in is empty, so nothing is lost.
  wsl.wslConf.network.generateHosts = false;

  # Release this WSL install was first created with; pins on-disk data
  # formats. NOT the old bare-metal 25.11. Only change after reading that
  # release's stateVersion migration notes.
  system.stateVersion = "26.05";

  nix.settings.trusted-users = [ "root" "luke" ];
  # The flake pins nixpkgs and NIX_PATH points at it; no channels.
  nix.channel.enable = false;

  # ./rebuild runs `nh os switch .`; `flake` is for a bare `nh os switch`.
  # Garbage collection comes from common/, so nh's own clean stays off.
  programs.nh = {
    enable = true;
    flake = "/home/luke/nixos";
  };

  # ===== Networking =====

  networking = {
    hostName = "nixnotdix";
    # calliope is statically addressed, so the router never learns a name for
    # it. The alias in home/ssh.nix resolves it for ssh only, which is why
    # `ssh calliope` works while mount.nfs reports "Name or service not known".
    hosts."192.168.0.10" = [ "calliope" ];
  };

  # ===== Users =====

  # The account itself comes from wsl.defaultUser.
  users.users.luke = {
    # Pinned rather than allocated, and "media" mirrors calliope's group: NFS
    # puts numeric ids on the wire, so both have to keep matching. 1000/3000
    # are what the two hosts already hold.
    uid = 1000;
    extraGroups = [ "wheel" "media" ];
  };

  users.groups.media.gid = 3000;

  # ===== Storage =====

  # calliope's media library. automount rather than a boot-time mount: WSL has
  # to come up whether or not the file server is awake, so the mount happens
  # on first access and unmounts again after ten idle minutes. WSL runs in
  # mirrored networking mode (C:\Users\lukec\.wslconfig), so calliope sees
  # the Windows host's own address, 192.168.0.76.
  fileSystems."/mnt/media" = {
    device = "calliope:/srv/media";
    fsType = "nfs";
    options = [
      "nfsvers=4.2"
      # Use an unprivileged source port. Windows drops replies to privileged
      # ports in WSL's mirrored mode; calliope exports `insecure` to this host
      # for it (hosts/calliope/nfs.nix).
      "noresvport"
      "noauto"
      "x-systemd.automount"
      "x-systemd.idle-timeout=600"
      "x-systemd.mount-timeout=10s"
      "_netdev"
    ];
  };

  # ===== SSH =====

  # Pin server host keys so a reinstall fails loudly instead of prompting.
  programs.ssh.knownHosts = {
    nixvps = {
      hostNames = [ "nixvps" "[66.228.49.38]:47291" ];
      publicKeyFile = ../../keys/nixvps.host.pub;
    };
    nixcraft = {
      hostNames = [ "nixcraft" "[96.30.206.210]:47291" ];
      publicKeyFile = ../../keys/nixcraft.host.pub;
    };
    calliope = {
      hostNames = [ "calliope" "[192.168.0.10]:47291" ];
      publicKeyFile = ../../keys/calliope.host.pub;
    };
    # Needed for `git push` over SSH, including the push at the end of ./rebuild.
    "github.com" = {
      hostNames = [ "github.com" ];
      publicKeyFile = ../../keys/github.com.pub;
    };
  };

  # ===== System Packages =====

  environment.systemPackages = with pkgs; [
    vim
    curl
    wget
    unzip
    htop
    ripgrep
    fd
    jq
    gh
    nodejs

    # nix tooling. nixfmt is for other projects: this repo is not formatted
    # (see docs/operations.md "Code style").
    nix-output-monitor
    nixfmt
    nil
  ];
}
