{ config, pkgs, ... }:

let
  serverName = "survival";
  serverDir = "/srv/minecraft/${serverName}";
  objective = "blocks_mined";
  consoleSocket =
    config.services.minecraft-servers.managementSystem.tmux.socketPath serverName;
in
{
  # Minecraft counts mined blocks per block type and has no total, so this sums
  # each player's stats file into one scoreboard objective. Show it in game:
  #   /scoreboard objectives setdisplay sidebar blocks_mined
  systemd.services."minecraft-blocks-mined-${serverName}" = {
    description = "Update the ${serverName} blocks mined scoreboard";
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
      # What the last run sent, as "uuid name total" lines. Delete it to resend
      # every score, e.g. after restoring a backup or removing the objective.
      sent="$STATE_DIRECTORY/sent"

      if ! tmux -S ${consoleSocket} has-session 2>/dev/null; then
        echo "server not running, nothing to do"
        exit 0
      fi

      console() {
        tmux -S ${consoleSocket} send-keys C-u "$1" Enter
        sleep 0.1
      }

      declare -A old_name old_total
      if [ -f "$sent" ]; then
        while read -r uuid name total; do
          old_name[$uuid]="$name"
          old_total[$uuid]="$total"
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

      # Harmless error in the console if it already exists.
      console 'scoreboard objectives add ${objective} dummy "Blocks Mined"'

      : > "$sent.new"
      while read -r uuid name; do
        stats="world/players/stats/$uuid.json"
        [ -f "$stats" ] || continue
        total="$(jq '[.stats["minecraft:mined"] // {} | .[]] | add // 0' "$stats")"

        previous="''${old_name[$uuid]:-}"
        if [ -n "$previous" ] && [ "$previous" != "$name" ]; then
          console "scoreboard players reset $previous ${objective}"
        fi

        # Operators see every console score change in chat, so skip no-ops.
        if [ "$previous" != "$name" ] || [ "''${old_total[$uuid]:-}" != "$total" ]; then
          console "scoreboard players set $name ${objective} $total"
        fi

        echo "$uuid $name $total" >> "$sent.new"
      done <<< "$players"

      mv "$sent.new" "$sent"
    '';
  };

  systemd.timers."minecraft-blocks-mined-${serverName}" = {
    description = "Update ${serverName} blocks mined every 15 minutes";
    wantedBy = [ "timers.target" ];
    timerConfig.OnCalendar = "*:0/15";
  };
}
