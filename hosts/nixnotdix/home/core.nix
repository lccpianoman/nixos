{ pkgs, ... }:

{
  home.username = "luke";
  home.homeDirectory = "/home/luke";
  # Matches system.stateVersion: this home was first created under WSL.
  home.stateVersion = "26.05";

  home.sessionVariables = {
    EDITOR = "vim";
    # The admin sops recipient is this SSH key converted to an age X25519 key,
    # which sops can't match from the SSH key itself. Run without a shell.
    SOPS_AGE_KEY_CMD = "${pkgs.ssh-to-age}/bin/ssh-to-age -private-key -i /home/luke/.ssh/id_ed25519";
  };

  programs.home-manager.enable = true;

  xdg.enable = true;

  # nh comes from programs.nh in configuration.nix.
  home.packages = with pkgs; [
    eza
    tree
    file
    just
    sops
    ssh-to-age
    killall
    fastfetch
    glow
    ansible
    claude-code
    github-copilot-cli
  ];

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };
}
