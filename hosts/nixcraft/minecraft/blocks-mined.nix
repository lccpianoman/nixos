{ config, pkgs, ... }:

let
  serverName = "survival";
  serverDir = "/srv/minecraft/${serverName}";
  consoleSocket =
    config.services.minecraft-servers.managementSystem.tmux.socketPath serverName;
in
{
  # Three scoreboard objectives computed from each player's stats file:
  #   blocks_mined    Minecraft only counts these per block type, with no total.
  #   playtime_hours  The datapacks' playtime scores only count from when they
  #                   first saw a player, so they fall short of the real total.
  #   foot_km         Walking, sprinting and crouching are separate stats. Wading,
  #                   swimming and climbing are left out on purpose.
  # Show one in game with:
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
      # What the last run sent, as "uuid name mined hours km" lines. Delete it
      # to resend every score, e.g. after restoring a backup or removing an
      # objective.
      sent="$STATE_DIRECTORY/sent"

      if ! tmux -S ${consoleSocket} has-session 2>/dev/null; then
        echo "server not running, nothing to do"
        exit 0
      fi

      console() {
        tmux -S ${consoleSocket} send-keys C-u "$1" Enter
        sleep 0.1
      }

      declare -A old_name old_mined old_hours old_km
      if [ -f "$sent" ]; then
        while read -r uuid name mined hours km; do
          old_name[$uuid]="$name"
          old_mined[$uuid]="$mined"
          old_hours[$uuid]="$hours"
          old_km[$uuid]="$km"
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
      console 'scoreboard objectives add blocks_mined dummy "Blocks Mined"'
      console 'scoreboard objectives add playtime_hours dummy "Playtime (hours)"'
      console 'scoreboard objectives add foot_km dummy "Distance on Foot (km)"'

      : > "$sent.new"
      while read -r uuid name; do
        stats="world/players/stats/$uuid.json"
        [ -f "$stats" ] || continue
        # play_time is in ticks, 20 a second; distances are in centimetres.
        read -r mined hours km <<< "$(jq -r '
          (.stats["minecraft:custom"] // {}) as $custom
          | [
              ([.stats["minecraft:mined"] // {} | .[]] | add // 0),
              (($custom["minecraft:play_time"] // 0) / 72000 | floor),
              ([$custom["minecraft:walk_one_cm", "minecraft:sprint_one_cm", "minecraft:crouch_one_cm"] // 0]
                | add / 100000 | floor)
            ]
          | join(" ")
        ' "$stats")"

        previous="''${old_name[$uuid]:-}"
        if [ -n "$previous" ] && [ "$previous" != "$name" ]; then
          console "scoreboard players reset $previous blocks_mined"
          console "scoreboard players reset $previous playtime_hours"
          console "scoreboard players reset $previous foot_km"
        fi

        # Operators see every console score change in chat, so skip no-ops.
        if [ "$previous" != "$name" ] || [ "''${old_mined[$uuid]:-}" != "$mined" ]; then
          console "scoreboard players set $name blocks_mined $mined"
        fi
        if [ "$previous" != "$name" ] || [ "''${old_hours[$uuid]:-}" != "$hours" ]; then
          console "scoreboard players set $name playtime_hours $hours"
        fi
        if [ "$previous" != "$name" ] || [ "''${old_km[$uuid]:-}" != "$km" ]; then
          console "scoreboard players set $name foot_km $km"
        fi

        echo "$uuid $name $mined $hours $km" >> "$sent.new"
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
