# nixcraft

Vultr VPS (x86_64, QEMU/KVM, 8 GB / 3 vCPU) running a Fabric Minecraft
server for version 26.4.1, managed by [nix-minecraft].

## Server

| | |
|---|---|
| Address | `mc.jukeluke.com:25565` |
| Data | `/srv/minecraft/survival` |
| Heap | fixed 6 GB (`-Xms6G -Xmx6G`, tuned G1GC) |
| Mode | survival, hard, whitelist enforced, online mode |
| Console | tmux session on `/run/minecraft/survival.sock` |

`server.properties` is declarative in `hosts/nixcraft/minecraft/server.nix`;
the whitelist and operators are shared with calliope's server in
`common/minecraft-players.nix`. Mods are pinned by URL and SHA-512 in
the same file; to add or update one:

```bash
nix run github:Infinidoge/nix-minecraft#nix-modrinth-prefetch -- <versionId>
```

Current mods: Fabric API, Carpet, Carpet Extra, Carpet TIS Addition, Servux,
Lithium, FerriteCore, Krypton, spark.

Carpet Extra is not from Modrinth: upstream stopped at 26.2, so it is the
`vvcDaDa/carpet-extra-rebirth` fork's 26.4 build, pinned from GitHub by the
SHA-256 digest GitHub publishes for the release asset. That fork's
maintainer bars Claude and other Anthropic tools from the repository, so
agents must not fetch, prefetch or review it; a person does any update to
that pin. If it ever has to go, Servux already serves Litematica's Easy
Place, which covers this world's `accurateBlockPlacement` rule.

The JVM heap must never be paged out, so `vm.swappiness` is 10; swap exists
only as an OOM backstop.

### Console

```bash
just minecraft                                   # from nixnotdix
tmux -S /run/minecraft/survival.sock attach      # on the host
```

Detach with `Ctrl-b d`. Stop the server with
`systemctl stop minecraft-server-survival`.

`luke` is in the `minecraft` group so the socket and the server files are
usable without sudo.

### Datapacks

Installed by hand in `world/datapacks`, not managed by Nix: Vanilla Tweaks'
afk display, anti enderman grief, track raw statistics and track statistics.
After a Minecraft update, download the matching builds from
[vanillatweaks.net], replace the zips and run `reload` in the console. Never
run a pack's `uninstall` function to update it: that deletes its scores.

### Live leaderboards

`hosts/nixcraft/minecraft/leaderboards.sc` is a Carpet (Scarpet) app that keeps
these objectives up to date as players play:

| Objective | Counts |
|---|---|
| `blocks_mined`, `items_crafted`, `items_dropped` | all of them; Minecraft only counts per type |
| `blocks_placed` | uses of items that are blocks, since there is no "placed" stat; carrots, potatoes and berries are not counted, since eating them counts as using them |
| `<block>_mined`, `<block>_placed` | one block: `obsidian`, `blue_ice` |
| `buttons_placed`, `dirt_placed`, `tnt_placed`, `saplings_planted` | groups of blocks; dirt includes grass blocks |
| `fires_put_out`, `bee_nests_broken`, `lecterns_broken` | bee nests include hives |
| `rockets_used`, `goat_horns_blown`, `rotten_flesh_eaten`, `stone_tool_uses`, `gold_tool_uses` | item uses |
| `elytra_swaps` | putting on an elytra or chestplate by right-clicking it |
| `foot_km` | walking, sprinting and crouching, not wading, swimming or climbing |
| `underwater_km`, `boat_km`, `happy_ghast_km` | other ways to travel |
| `poppies_picked_up`, `bells_rung`, `times_slept`, `times_left` | `times_left` is leaving the server |
| `hearts_blocked` | damage blocked by shields |
| `playtime_hours` | the datapacks' own playtime scores miss time from before they first saw a player |
| `deaths_per_100h`, `jumps_per_hour`, `hearts_lost_per_death`, `beds_per_10_sleeps` | ratios, updated once a minute |
| `minutes_since_sleep` | time played since last sleeping, updated once a minute |
| `longest_life` | most hours played without dying, from 2026-12-30 on |
| `chat_messages` | chat messages, from 2026-12-30 on |

Names and titles say what is counted.

To show one in game (`list` instead of `sidebar` for the Tab list):

```
/scoreboard objectives setdisplay sidebar playtime_hours
```

To change or add a board, edit the file and run this from nixnotdix:

```bash
just leaderboards
```

That copies it to `world/scripts` and reloads it, with no rebuild or server
restart. It is kept out of Nix for that reason: nix-minecraft's `symlinks` and
`files` are part of the server's unit, so changing one restarts the server.

Each player's scores are recounted from their own stats when they join, so the
boards correct themselves after a crash or a restored backup. The exceptions
are `longest_life` and `chat_messages`, which exist only on the scoreboard. Bots spawned with
`/player` are ignored. The app needs Carpet, so after a Minecraft update check
that the server log says `App leaderboards loaded`.

### World backups

`minecraft-backup-survival.timer` runs nightly at 04:00 (±10 min), pausing
saves (`save-off`, `save-all flush`) before archiving the world to
`/var/backup/minecraft/survival-<stamp>.tar.zst` and resuming them after.
Mods, logs, caches and libraries are excluded. Archives older than 14 days
are deleted.

Backups are local to the VPS; there is no offsite copy.

## Users and secrets

`luke` has a password so `wheel` can `sudo` and the Vultr web console is
usable. SSH is key-only and root login is disabled everywhere, so without it
there would be no recovery path. The hash is a sops secret
(`secrets/nixcraft/users.yaml`) marked `neededForUsers`, which lands it in
`/run/secrets-for-users` before users are created.

## Installation

Installed with [nixos-anywhere] and the disko layout in
`hosts/nixcraft/disko.nix` (GPT, 512 MB ESP, ext4 root on `/dev/vda`).
Vultr boots UEFI; a BIOS/`bios_grub` layout drops to the UEFI shell.

Requirements: UEFI boot, disk at `/dev/vda`, SSH key attached at provider
install time.

```bash
nix run github:nix-community/nixos-anywhere -- \
  --flake .#nixcraft \
  --extra-files /tmp/nixcraft-files \
  root@<IP>
```

`--extra-files` must seed the host's SSH host key at
`/tmp/nixcraft-files/etc/ssh/ssh_host_ed25519_key` (mode `0600`, plus the
`.pub`). sops decrypts with that key, so without it the first activation
cannot unlock any secret, and a freshly generated key would not match the
recipient in `.sops.yaml`. Seeding it also keeps `keys/nixcraft.host.pub`
valid across a reinstall, so the `knownHosts` pin on nixnotdix does not
break.

[nix-minecraft]: https://github.com/Infinidoge/nix-minecraft
[nixos-anywhere]: https://github.com/nix-community/nixos-anywhere
[vanillatweaks.net]: https://vanillatweaks.net
