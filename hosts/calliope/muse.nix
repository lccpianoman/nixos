{ config, pkgs, ... }:

# Muse, a Discord music bot for one private server. Spotify links are looked
# up through Spotify's API and played from the matching YouTube video.
#
# It lives here rather than on nixcraft because YouTube refuses most videos
# from Vultr's addresses ("Sign in to confirm you're not a bot") and accepts
# the home connection. Outbound only: no port, no Caddy vhost.

let
  muse = pkgs.callPackage ./muse/package.nix { };
in
{
  sops.secrets."muse.env" = {
    sopsFile = ../../secrets/calliope/muse.env;
    format = "dotenv";
    key = "";
    restartUnits = [ "muse.service" ];
  };

  systemd.services.muse = {
    description = "Muse Discord music bot";
    wantedBy    = [ "multi-user.target" ];
    wants       = [ "network-online.target" ];
    after       = [ "network-online.target" ];

    environment = {
      DATA_DIR    = "%S/muse";
      HOME        = "%S/muse";
      CACHE_LIMIT = "10GB";
    };

    serviceConfig = {
      ExecStart       = "${muse}/bin/muse";
      EnvironmentFile = config.sops.secrets."muse.env".path;
      Restart         = "always";
      RestartSec      = 10;
      # Node exits 143 on SIGTERM; without this every stop reads as a failure.
      SuccessExitStatus = 143;

      DynamicUser    = true;
      StateDirectory = "muse";
      UMask          = "0077";

      # /play accepts any URL and hands it to ffmpeg, so without this anyone in
      # the Discord server could reach the LAN and the localhost-only services
      # behind Caddy. DNS is unaffected: the resolvers are public.
      IPAddressDeny = [
        "localhost"
        "link-local"
        "multicast"
        "10.0.0.0/8"
        "172.16.0.0/12"
        "192.168.0.0/16"
      ];
      InaccessiblePaths = [ "-/srv" ];

      NoNewPrivileges       = true;
      ProtectSystem         = "strict";
      ProtectHome           = true;
      PrivateTmp            = true;
      PrivateDevices        = true;
      ProtectClock          = true;
      ProtectHostname       = true;
      ProtectKernelLogs     = true;
      ProtectKernelModules  = true;
      ProtectKernelTunables = true;
      ProtectControlGroups  = true;
      ProtectProc           = "invisible";
      LockPersonality       = true;
      RestrictNamespaces    = true;
      RestrictRealtime      = true;
      RestrictSUIDSGID      = true;
      CapabilityBoundingSet   = "";
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" "AF_NETLINK" ];
      SystemCallArchitectures = "native";

      # Shares the host with Plex; a runaway ffmpeg should not be felt there.
      MemoryMax = "2G";
      CPUQuota  = "400%";
    };
  };
}
