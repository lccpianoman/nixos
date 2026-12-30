{ config, lib, pkgs, ... }:

let
  serverName = "survival";
  serverDir = "/srv/minecraft/${serverName}";
  consoleSocket =
    config.services.minecraft-servers.managementSystem.tmux.socketPath serverName;

  # Scoreboard objectives, in the order the jq program in the script prints them.
  boards = [
    # Minecraft only counts these per block type, with no total.
    { name = "blocks_mined"; title = "Blocks Mined"; }
    # The datapacks' playtime scores only count from when they first saw a
    # player, so they fall short of the real total.
    { name = "playtime_hours"; title = "Playtime (hours)"; }
    # Walking, sprinting and crouching are separate stats. Wading, swimming and
    # climbing are left out on purpose.
    { name = "foot_km"; title = "Distance on Foot (km)"; }
    # There is no "placed" stat, only "used" per item, which for a block's item
    # means placing it.
    { name = "blocks_placed"; title = "Blocks Placed"; }
  ];

  # Which items are blocks, read from the server jar so new blocks are picked up
  # with each Minecraft update: an item that places a block shares its name.
  mcVersion = lib.head (lib.splitString "-fabric-"
    config.services.minecraft-servers.servers.${serverName}.package.version);
  serverJar =
    pkgs.vanillaServers."vanilla-${lib.replaceStrings [ "." ] [ "_" ] mcVersion}".src;
  blockItems = pkgs.runCommand "minecraft-block-items-${mcVersion}.json" {
    nativeBuildInputs = with pkgs; [ unzip jq ];
  } ''
    unzip -p ${serverJar} META-INF/versions/${mcVersion}/server-${mcVersion}.jar > server.jar
    unzip -p server.jar assets/minecraft/lang/en_us.json > lang.json
    # Added by hand: items whose block has a different name. Carrots, potatoes
    # and berries are left out, since eating one counts as using it too. The
    # wheat block is only ever placed as seeds; the wheat item is not a block.
    jq '
      [keys[] | select(test("^block\\.minecraft\\.[a-z0-9_]+$")) | ltrimstr("block.minecraft.")]
      - ["wheat"]
      + ["redstone", "string", "cocoa_beans", "wheat_seeds", "beetroot_seeds",
         "melon_seeds", "pumpkin_seeds", "torchflower_seeds", "pitcher_pod"]
      | map({ key: ("minecraft:" + .), value: true }) | from_entries
    ' lang.json > $out
    # An empty list would silently zero every score.
    jq -e 'length > 500 and has("minecraft:stone")' $out > /dev/null
  '';
in
{
  # Scoreboard objectives computed from each player's stats file. Show one with:
  #   /scoreboard objectives setdisplay sidebar blocks_mined
  systemd.services."minecraft-blocks-mined-${serverName}" = {
    description = "Update the ${serverName} stats file scoreboards";
    after = [ "minecraft-server-${serverName}.service" ];

    serviceConfig = {
      Type = "oneshot";
      User = config.services.minecraft-servers.user;
      Group = config.services.minecraft-servers.group;
      StateDirectory = "minecraft-blocks-mined";
    };

    path = with pkgs; [ tmux jq coreutils ];

    script = ''
      set -euo pipefail

      cd ${serverDir}
      # What the last run sent: "uuid name", then one score per board. Delete it
      # to resend every score, e.g. after restoring a backup or removing an
      # objective. A board added since then has no old score, so it is sent.
      sent="$STATE_DIRECTORY/sent"

      if ! tmux -S ${consoleSocket} has-session 2>/dev/null; then
        echo "server not running, nothing to do"
        exit 0
      fi

      console() {
        tmux -S ${consoleSocket} send-keys C-u "$1" Enter
        sleep 0.1
      }

      boards=(${lib.concatMapStringsSep " " (b: b.name) boards})

      declare -A old_name old_scores
      if [ -f "$sent" ]; then
        while read -r uuid name scores; do
          old_name[$uuid]="$name"
          old_scores[$uuid]="$scores"
        done < "$sent"
      fi

      # Only whitelisted players, which is what keeps Carpet bots out. Scores
      # belong to names, not UUIDs, and whitelist.json keeps a player's old name
      # after a rename, so prefer the name they last joined with. The name
      # check is there because names get typed into the server console.
      players="$(jq -r --slurpfile cache usercache.json '
        (reduce $cache[0][] as $e ({}; .[$e.uuid] = $e.name)) as $names
        | .[]
        | [.uuid, ($names[.uuid] // .name)]
        | select(.[0] | test("^[0-9a-f-]{36}$"))
        | select(.[1] | test("^[A-Za-z0-9_]{1,16}$"))
        | join(" ")
      ' whitelist.json)"

      # Harmless errors in the console if they already exist.
      ${lib.concatMapStringsSep "\n      " (b:
        "console 'scoreboard objectives add ${b.name} dummy \"${b.title}\"'") boards}

      : > "$sent.new"
      while read -r uuid name; do
        stats="world/players/stats/$uuid.json"
        [ -f "$stats" ] || continue
        # play_time is in ticks, 20 a second; distances are in centimetres.
        scores="$(jq -r --slurpfile blocks ${blockItems} '
          (.stats["minecraft:custom"] // {}) as $custom
          | [
              ([.stats["minecraft:mined"] // {} | .[]] | add // 0),
              (($custom["minecraft:play_time"] // 0) / 72000 | floor),
              ([$custom["minecraft:walk_one_cm", "minecraft:sprint_one_cm", "minecraft:crouch_one_cm"] // 0]
                | add / 100000 | floor),
              ([.stats["minecraft:used"] // {} | to_entries[] | select($blocks[0][.key]) | .value] | add // 0)
            ]
          | join(" ")
        ' "$stats")"

        previous="''${old_name[$uuid]:-}"
        renamed=
        [ "$previous" = "$name" ] || renamed=1
        read -ra new <<< "$scores"
        read -ra old <<< "''${old_scores[$uuid]:-}"

        for i in "''${!boards[@]}"; do
          if [ -n "$previous" ] && [ -n "$renamed" ]; then
            console "scoreboard players reset $previous ''${boards[i]}"
          fi
          # Operators see every console score change in chat, so skip no-ops.
          if [ -n "$renamed" ] || [ "''${old[i]:-}" != "''${new[i]}" ]; then
            console "scoreboard players set $name ''${boards[i]} ''${new[i]}"
          fi
        done

        echo "$uuid $name $scores" >> "$sent.new"
      done <<< "$players"

      mv "$sent.new" "$sent"
    '';
  };

  systemd.timers."minecraft-blocks-mined-${serverName}" = {
    description = "Update ${serverName} stats file scoreboards every 15 minutes";
    wantedBy = [ "timers.target" ];
    timerConfig.OnCalendar = "*:0/15";
  };
}
