# nixnotdix

Development environment: [NixOS-WSL](https://github.com/nix-community/NixOS-WSL)
running under WSL2 on the Windows desktop. The only host on `nixos-unstable`
(the servers track `nixos-26.11`) and the only host that uses home-manager;
its user environment is `hosts/nixnotdix/home.nix` and the modules under
`hosts/nixnotdix/home/`.

This machine used to be a bare-metal Sway/NVIDIA gaming workstation under the
same name. That configuration (SwayFX, greetd, Steam, Firefox theming, the
NVIDIA, SwayFX and CloneHero pins) is preserved on the `nixnotdix-desktop`
branch.

## Layout

| File | Contents |
|---|---|
| `configuration.nix` | WSL module, `nh`, uid/gid pins, `/mnt/media`, pinned host keys, system packages |
| `home/core.nix` | User packages, `SOPS_AGE_KEY_CMD`, direnv + nix-direnv |
| `bash.nix` | History, eza aliases, the truecolour prompt |
| `home/git.nix` | Identity from `common/identity.nix` |
| `home/ssh.nix` | `ssh nixvps` / `ssh nixcraft` / `ssh calliope` aliases |
| `home/btop.nix` | btop with the dusk theme |
| `theme.nix` | The dusk palette, now only for the prompt and btop |

## Channel

`flake.nix` builds nixnotdix with `nixpkgs-unstable.lib.nixosSystem`, and both
`home-manager` (master) and `nixos-wsl` follow `nixpkgs-unstable`. Nothing on
the servers may come from that input. `system.stateVersion` and
`home.stateVersion` are `26.05`, the release this WSL install was created with,
not the old bare-metal `25.11`.

## Keys and secrets

`~/.ssh/id_ed25519` is the same key as `keys/luke-nixnotdix.pub`, carried over
from the bare-metal install. It is the admin key on every server and the admin
sops recipient, so this is still where secrets are edited from; see
[Keys and secrets](secrets.md).

## Network

- WSL2 runs in mirrored networking mode (`networkingMode=mirrored` in
  `C:\Users\lukec\.wslconfig`, outside this repo), so it shares the Windows
  host's LAN address, `192.168.0.76`. Keep that address DHCP-reserved:
  calliope's NFS export names it. `wsl.wslConf.network.generateHosts` is off
  so `networking.hosts` actually reaches `/etc/hosts`.
- Pinned server host keys in `programs.ssh.knownHosts` for `nixvps`,
  `nixcraft`, `calliope` and `github.com`.
- SSH aliases in `home/ssh.nix` so `ssh calliope` / `ssh nixvps` / `ssh
  nixcraft` work with the right port and key. `calliope` also has a
  `networking.hosts` entry, which is what lets `mount.nfs` resolve it.
- `/mnt/media` is an NFSv4.2 automount of `calliope:/srv/media`. It mounts on
  first access and unmounts after ten idle minutes, so WSL starts fine when
  the file server is off. It mounts with `noresvport` and calliope exports
  `insecure` to `192.168.0.76` only: WSL cannot use a privileged source port
  (NAT rewrites it, and in mirrored mode Windows drops the replies), and the
  default `secure` export refuses anything else with "Operation not
  permitted". `luke` is pinned to uid 1000 and the `media` group to
  gid 3000 to match calliope, because NFS puts numeric ids on the wire.

## Software

- **Development**: Claude Code, GitHub Copilot CLI, `gh`, Node.js, Git, Vim,
  direnv + nix-direnv, `nil`, `nixfmt` (for other projects; this repo is not
  formatted)
- **CLI**: eza, tree, file, btop, htop, fastfetch, glow, ripgrep, fd, jq,
  ansible, `nh`, `nix-output-monitor`, `just`, sops + ssh-to-age
