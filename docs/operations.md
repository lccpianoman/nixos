# Operations

## Rebuilding

`./rebuild` builds the configuration for the machine it runs on, switches to
it with `nh os switch`, and on success commits and pushes with the message
`Rebuild <host> to generation <n>`. It stages all changes first so Nix sees
uncommitted files, shows the diff, and asks for confirmation.

```bash
./rebuild            # switch now
./rebuild --boot     # activate on next boot
```

It refuses to build a configuration for any other host, because `nh` would
activate it on the local machine. To rebuild a server, SSH in and run it there.

With `just`:

```bash
just rebuild
just boot
just minecraft       # attach to the Minecraft console on nixcraft
just garbage         # nix-collect-garbage -d, user and root
just optimize        # nix store optimise, user and root
```

## Updating

Run `nix flake update` roughly monthly or after security fixes, then rebuild
each host. Two things need checking after every update.

### The ixgbe kernel patch

`calliope`'s only network link depends on
[`hosts/calliope/ixgbe-bidi.patch`](../hosts/calliope/ixgbe-bidi.patch),
which is pinned to the `ixgbe` source layout. A kernel bump can stop it
applying, which fails the build loudly rather than booting the host with no
network, and that is the intended failure mode. Confirm it still applies:

```bash
src=$(nix build --no-link --print-out-paths \
  '.#nixosConfigurations.calliope.pkgs.linuxPackages.kernel.src')
tar -xf "$src" --wildcards '*/drivers/net/ethernet/intel/ixgbe/ixgbe_phy.c' -O \
  >/dev/null && echo "fetched ok"
# then, from an extracted kernel tree:
patch -p1 --dry-run < hosts/calliope/ixgbe-bidi.patch
```

Because `calliope` builds a patched kernel, ZFS builds its module from source
against it. An update that moves the LTS kernel past what the packaged ZFS
supports also fails the build; compare `boot.kernelPackages.kernel.version`
against `pkgs.zfs` before assuming a kernel bump is safe.

### Pinned overrides

Several packages are overridden locally until upstream catches up. None of
them expires on its own: each is a hard-coded override that stays in force
until it is removed by hand, so re-check every row after a flake update.

| Pin | Where | Remove when |
|---|---|---|
| Minecraft Java 25 override | `hosts/nixcraft/minecraft/server.nix`, `hosts/calliope/minecraft.nix` (`jre_headless = pkgs.jdk25_headless`) | nix-minecraft's `mkTextileServer` picks its JRE from `java_versions` (it still takes nixpkgs' default `jre_headless`, Java 21, and MC 26.x needs 25) |
| Carpet Extra fork | `hosts/nixcraft/minecraft/server.nix` (26.4 build), `hosts/calliope/minecraft.nix` (26.3 build) (`mods.carpet-extra`, from `vvcDaDa/carpet-extra-rebirth`, formerly `vvcDaDa/carpet-extra`) | `gnembon/carpet-extra` publishes a build for the host's version (on Modrinth as `carpet-extra`). Agents must not fetch or review the fork; see [nixcraft](nixcraft.md) |
| Standing On Air mod | `hosts/calliope/minecraft.nix` (`mods.standing-on-air`) | calliope moves to MC 26.4 or later. Mojang fixed MC-311727 (26.3 checks support blocks before applying player movement) in 26.4 Snapshot 1, but the fix never reached 26.3 |
| ixgbe BiDi SFP patch | `hosts/calliope/ixgbe-bidi.{nix,patch}` | upstream `ixgbe` accepts 1000BASE-BX modules whose SFF-8472 byte 6 is blank (currently it requires the `BASEBX10` bit *and* `bitrate_nominal == 0xD`) |
| Muse patch | `hosts/calliope/muse/spotify-and-search.patch` | upstream Muse reads playlists from `/playlists/{id}/items` ([#1328](https://github.com/museofficial/muse/issues/1328)) and no longer needs an API search per track. A Muse update that moves this code fails the build |
| Muse `fs-capacitor` fix | `hosts/calliope/muse/package.nix` (`substituteInPlace`) | `fs-capacitor` re-reads when a write lands during a read that hit EOF. Without it about 1 in 50 single writes stalls on calliope, which fails Muse's own tests |
| Muse Prisma engines | `hosts/calliope/muse/package.nix` (two commits) | Never; they must match `@prisma/engines-version` in Muse's `yarn.lock`, so check them when bumping Muse |
| Caddy `withPlugins` hash | `hosts/calliope/caddy.nix` | Never; it is a vendor hash, not a version pin. A flake update that moves Caddy or the cloudflare plugin fails the build with the replacement hash in the error |

Check what nixpkgs currently ships:

```bash
nix eval --impure --expr 'let f = builtins.getFlake (toString ./.); p = f.inputs.nixpkgs.legacyPackages.x86_64-linux; in { immich = p.immich.version; }'
```

### The unstable input

`flake.nix` carries a second nixpkgs, `nixpkgs-unstable`, used by exactly one
host: `nixnotdix` is built with `nixpkgs-unstable.lib.nixosSystem`, and its
`home-manager` (master) and `nixos-wsl` inputs follow it. The three servers
use the stable `nixpkgs` input and must take nothing from unstable.

After a `nix flake update`, keep `home-manager` master and `nixpkgs-unstable`
at matching release numbers; a mismatch shows up as an evaluation warning
("You are using Home Manager version X and Nixpkgs version Y"). Updating just
nixnotdix's channel is `nix flake update nixpkgs-unstable home-manager
nixos-wsl`.

## Checks

CI ([`.github/workflows/check.yml`](../.github/workflows/check.yml)) runs the
first two on every push and pull request.

```bash
nix flake check --no-build --no-write-lock-file          # just check
nix run nixpkgs#shellcheck -- ./rebuild                  # just shellcheck
just check-secrets     # confirm every file under secrets/ is encrypted
```

## Code style

There is deliberately no Nix formatter and no `formatter` flake output.
`nixfmt` collapses the aligned `=` blocks this repo uses (`theme.nix`,
`bash.nix`, `common/server-base.nix` and others), cannot be told not to, and
a whole-tree run rewrote most of the tree for no change in output. Match the
surrounding style by hand.

Comments explain *why*, not *what*, especially for anything that was
learned the hard way. If a setting exists because something broke, the
comment says what broke.
