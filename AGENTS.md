# nixos config (agent notes)

## Source of truth
- `README.md` is the overview; `docs/` is the human/operational source of
  truth (one page per host, plus `docs/operations.md` and `docs/secrets.md`).
- This file (`AGENTS.md`) is for agent instructions and quick repo context.
  `CLAUDE.md` is a local, gitignored symlink to it; edit `AGENTS.md`.
- If they drift, trust `docs/` and update this file.

## Hosts
| Host | Role |
|---|---|
| `nixnotdix` | NixOS-WSL dev environment on the Windows desktop (nixos-unstable, home-manager; old bare-metal desktop config is on the `nixnotdix-desktop` branch) |
| `nixvps` | Linode VPS (Vaultwarden behind Caddy) |
| `nixcraft` | Vultr VPS (Minecraft server) |
| `calliope` | Dell R730xd home file server (fibre-only, patched ixgbe, 12-disk raidz2 `storage` pool, media stack behind Caddy, public test Minecraft server, Discord music bot; see `docs/calliope-media.md`) |

## Repo layout (high-level)
```text
AGENTS.md              (CLAUDE.md -> AGENTS.md, local and gitignored)
README.md
flake.nix
flake.lock
rebuild
justfile
docs/
common/
  default.nix
  server-base.nix
  identity.nix
  minecraft-players.nix
  cloudflare-ranges.nix  (Caddy trusted proxies on nixvps and calliope)
hosts/
  nixnotdix/           (WSL: configuration.nix, home.nix, home/, bash.nix, theme.nix)
  nixvps/
  nixcraft/
  calliope/
keys/
  luke-nixnotdix.pub
  nixvps.host.pub
  nixcraft.host.pub
  calliope.host.pub
  github.com.pub
secrets/
.sops.yaml
.githooks/pre-commit
.github/workflows/check.yml
```

## Keys and secrets
- `keys/` is public keys only: safe to commit, safe to publish.
- Private keys never leave the machine that generated them. The repo is
  public, so servers need no credential to pull, but calliope (SSH remote)
  and nixvps hold hand-made `lccpianoman` account keys; nixcraft holds none.
  Current state and the risk are in `docs/secrets.md` "How servers reach
  GitHub". Never copy the admin private key to a server to make a push work.
- Secrets are sops-nix encrypted under `secrets/`, decrypted at activation with
  each host's SSH host key. Recipients live in `.sops.yaml`.
- Never write a plaintext secret into the repo, and never `cat` one into a
  transcript. Pipe host → `sops` directly.
- `.githooks/pre-commit` blocks unencrypted files under `secrets/`. Enable with
  `just hooks`. Never bypass it with `--no-verify`.

## Hard rules
- Never run `./rebuild` or `nix flake update` in automation; Luke runs those manually.
- After any Luke-run `nix flake update`, re-check pin removal conditions and report.
- No Nix formatter, on purpose: don't run `nix fmt` and don't re-add a
  `formatter` output. `nixfmt` collapses the aligned `=` blocks this repo uses
  and rewrites most of the tree for zero change in output. Match local style
  by hand; see `docs/operations.md` "Code style". nixnotdix installs `nixfmt`
  for other projects; that is not permission to run it here.
- Never add calliope's twelve SAS disks to `hosts/calliope/disko.nix`, and never
  describe the `storage` pool declaratively. That file covering only the boot
  NVMe is what makes `disko --mode destroy,format,mount` unable to wipe 82 TiB
  of data. The pool is created by hand; see `docs/calliope-storage.md`.
- No em dashes anywhere: not in docs, not in code comments, not in commit
  messages. Use a comma, colon, semicolon, parentheses or a new sentence
  instead. `git grep -P '\x{2014}'` must match nothing.

## Active pins to re-check after flake updates
The table of pinned overrides, where each lives and when it can be removed,
is `docs/operations.md` "Pinned overrides". Keep that table current when
adding or removing a pin. Check what nixpkgs ships with:
```bash
nix eval --impure --expr 'let f = builtins.getFlake (toString ./.); p = f.inputs.nixpkgs.legacyPackages.x86_64-linux; in { immich = p.immich.version; }'
```

## Notes
- `rebuild` only applies to the local host where it runs. It reads the new
  generation number from `nh os info`, whose marker differs by channel: stable
  `nh` prints `(current)`, while `nh` 4.5 on unstable (nixnotdix) prints
  `(running, boot)`. The awk pattern matches both; keep it that way.
- `flake.nix` has a second nixpkgs input, `nixpkgs-unstable`, used only by
  `nixnotdix` (built with `nixpkgs-unstable.lib.nixosSystem`; `home-manager`
  master and `nixos-wsl` follow it). The servers stay on stable `nixpkgs` and
  must take nothing from unstable. See `docs/operations.md` "The unstable
  input".
- `nixnotdix` is WSL: no bootloader, kernel, GPU or desktop config belongs in
  it. Its `stateVersion` is `26.05` (when the WSL install was created), not
  the old bare-metal `25.11`; never "restore" that.
- `nixnotdix` keeps `wsl.wslConf.network.generateHosts = false`. With it on,
  WSL rewrites `/etc/hosts` and drops `networking.hosts`, so `mount.nfs` can no
  longer resolve `calliope`. The ssh alias still works, which hides the problem.
- `nixnotdix`'s `/mnt/media` NFS automount MUST keep `noresvport`, and
  `hosts/calliope/nfs.nix` keeps a separate `insecure` export for
  `192.168.0.76` only (the Windows host, DHCP-reserved; WSL runs in mirrored
  networking mode). WSL cannot send from a privileged port, so removing
  either side makes the mount fail with "Operation not permitted". Don't widen
  `insecure` to the rest of the LAN. Details in `docs/nixnotdix.md` "Network".
- `nixcraft`'s custom scoreboards are a Carpet script,
  `hosts/nixcraft/minecraft/leaderboards.sc`, deployed with `just leaderboards`
  and deliberately not through Nix: nix-minecraft's `symlinks`/`files` are part
  of the server unit, so managing it there would restart the server on every
  edit. See `docs/nixcraft.md` "Live leaderboards".
- `nixnotdix` uses home-manager; `nixvps`, `nixcraft` and `calliope` are
  NixOS-only.
- `calliope`'s media services (`hosts/calliope/{caddy,plex,qbittorrent,
  prowlarr,radarr,sonarr,seerr,immich,dashboard}.nix`) are localhost-only
  behind Caddy except Plex; the Caddy vhosts other than Seerr's two public
  names carry a `remote_ip` LAN guard that must never be removed, because
  80/443 are forwarded from the router. `request.jukeluke.com` runs a
  `forward_auth` past `seerr-gate` (`seerr.nix`), a prank that 502s one
  Seerr user there so only the second domain works for them; it must keep
  failing open (`handle_errors 502` in `caddy.nix`) so a dead gate never
  takes Seerr down for everyone. qBittorrent's `qBittorrent.conf` is fully
  declarative (rewritten every start) and only that service is routed through
  the `wg-qb` tunnel, by a `uidrange` policy rule plus a per-uid kill switch;
  details in `docs/calliope-media.md`. Do not "simplify" that to an fwmark
  set in `mangle OUTPUT`: a mark lands after `connect()` has already pinned
  the socket's source address, so the reroute is refused and everything not
  explicitly bound to `wg-qb` (DNS especially) silently falls back to `eno1`
  and gets rejected. That bug was shipped once already.
- The kill switch MUST keep its `-m mark --mark` ACCEPT for WireGuard's own
  encrypted output. qBittorrent's packets cross OUTPUT twice (plaintext to
  wg-qb, then the encrypted outer packet out eno1), and WireGuard does not
  orphan the skb, so the outer packet still carries uid 996. Without the
  exemption the kill switch strangles the tunnel: nothing reaches the VPN
  while `wg show` looks perfectly healthy. Diagnose with
  `sudo iptables -L OUTPUT -nvx | grep 996`: exactly equal ACCEPT and REJECT
  counters mean the outer packets are being killed.
- `secrets/calliope/wg-qb.conf` MUST carry `Table = off` and MUST NOT carry a
  `DNS =` line. Without the first, `AllowedIPs = 0.0.0.0/0` gives wg-quick a
  host-wide default route that moves every service onto the VPN and breaks
  inbound Seerr via asymmetric routing; the second makes wg-quick run
  `resolvconf -x` and replace the whole host's resolvers. Never "fix" a
  qBittorrent connectivity problem by restoring either one.
- `calliope`'s Discord music bot (`hosts/calliope/muse.nix`, package in
  `hosts/calliope/muse/`) MUST keep its `IPAddressDeny`: `/play` hands any URL
  to ffmpeg, which would otherwise reach the LAN and the localhost services.
  Don't move it to nixcraft; YouTube blocks Vultr's addresses. See
  `docs/calliope.md` "Music bot".
- `caddy.nix` on calliope pins a `withPlugins` vendor hash; a flake update
  that moves Caddy or the cloudflare plugin fails the build with the
  replacement hash in the error. The two `secrets/calliope/*` files were
  committed as encrypted REPLACE_ME placeholders; Luke fills them with `sops`.
- `calliope` is fibre-only and its link depends on the `ixgbe` kernel patch.
  If that patch stops applying the host boots with no network and needs a
  physical console, so never "fix" a patch conflict by dropping the patch.
  The copper i350 ports are left unconfigured on purpose: a second interface on
  the same subnet gives two default routes and reverse-path-filtered replies.
- `calliope`'s `storage` datasets are `mountpoint=legacy` and mounted from
  `hosts/calliope/zfs.nix`, not by `zfs-mount.service`: `systemd.targets.zfs` is
  only `wantedBy` multi-user.target, never ordered before it, so ZFS-native
  mounts race the services reading them. Keep new datasets in `fileSystems`, and
  keep `nofail` on them; an unimportable pool must never hold up this host's
  boot. Services that read the pool get `RequiresMountsFor` instead.
- Immich (`hosts/calliope/immich.nix`) is LAN-only on purpose. Never give it
  a public/Cloudflare vhost. Its `mediaLocation` is `/srv/photos/immich`, not
  `/srv/photos`: the module tmpfiles-enforces `immich:immich 0700` on that
  path, which would fight zfs.nix's `2775 luke media` rule at the dataset
  root. Keep its `RequiresMountsFor = /srv/photos`; without it the module's
  tmpfiles rule recreates the store on the bare NVMe when the pool fails to
  import, and uploads land on the OS disk.
- `calliope` builds a patched kernel, so ZFS builds its module against it from
  source, so a `nix flake update` that moves the LTS kernel past what the packaged
  ZFS supports fails the build. Check `boot.kernelPackages.kernel.version`
  against `pkgs.zfs` before assuming a kernel bump is safe.
