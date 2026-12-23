{ pkgs, lib, ... }:

let
  serverName = "survival";
  dataDir = "/srv/minecraft";

  # Mods are pinned by URL + hash for reproducible rebuilds. To add/update, run:
  #   nix run github:Infinidoge/nix-minecraft#nix-modrinth-prefetch -- <versionId>
  mods = {
    fabric-api = pkgs.fetchurl {
      url = "https://cdn.modrinth.com/data/P7dR8mSH/versions/PBs6hru1/fabric-api-0.170.1%2B26.4.1.jar";
      sha512 = "376b56e67cd1fba6d07580b5fe905e7a8ae9b624aa19ea5014cee05e077c72153f50a03b6c23dc8f3f28069c86418260149201a787eb21a7aed4c07852d0f5f4";
    };
    carpet = pkgs.fetchurl {
      url = "https://cdn.modrinth.com/data/TQTTVgYE/versions/3vL3AIxh/fabric-carpet-26.4.1%2Bv261219.jar";
      sha512 = "0c57e34ba36c529a62d82d309c4446a4a425b8637a8788aba54623f42d20c0ba3d76beeeb23e27475bf9d6b4cca34e4b180875173b00052865693c22729f3b88";
    };
    # Upstream (gnembon) stopped at 26.2. This is the vvcDaDa/carpet-extra-rebirth
    # fork's v26.4 release, pinned by the sha256 digest GitHub publishes for the
    # asset; its maintainer bars Claude from the repo, so the jar was never
    # fetched or reviewed by an agent. Built for 26.4, not 26.4.1: if its
    # fabric.mod.json rejects 26.4.1, the server fails at start with a
    # dependency error naming carpet-extra. Swap back once upstream ships 26.4.
    carpet-extra = pkgs.fetchurl {
      url = "https://github.com/vvcDaDa/carpet-extra-rebirth/releases/download/v26.4/carpet-extra-26.4.jar";
      sha256 = "9c699e0e817bd7193969920e8435671d555e349ce470d926e8049f11bb6023d5";
    };
    carpet-tis-addition = pkgs.fetchurl {
      url = "https://cdn.modrinth.com/data/jE0SjGuf/versions/xzIQiKBL/carpet-tis-addition-v1.85.2-mc26.4.1.jar";
      sha512 = "ecfe03a6e585196942aac35c77a184d0da48bc3cf18ea6c09e55fe85ab0b5b2480470a33f7f581d70178226c18091bae99f824e2471897daad0c737fd4e6a461";
    };
    servux = pkgs.fetchurl {
      url = "https://cdn.modrinth.com/data/zQhsx8KF/versions/ktzhKzo4/servux-fabric-26.4.1-0.13.1.jar";
      sha512 = "43f53ea8b8cc380a9ac7a76b8816bc9d6bd9d1e3ec9fc507337e64389e2424ac484953a138ce7ffdb60918d8b440c86230b46349ca9cb6bf358be8cba2aabc6d";
    };
    lithium = pkgs.fetchurl {
      url = "https://cdn.modrinth.com/data/gvQqBUqZ/versions/8yeb3Imo/lithium-fabric-0.27.1%2Bmc26.4.jar";
      sha512 = "fa48f8b2626f7186eb8764dd29e946f489e0b158696e69e1626a204b0036d1d95964f50f774ab18097ed4b71ffeafd6b9d1b1fb8ca10eaa1eec10d1ca2b2599a";
    };
    ferritecore = pkgs.fetchurl {
      url = "https://cdn.modrinth.com/data/uXXizFIs/versions/d5ddUdiB/ferritecore-9.0.0-fabric.jar";
      sha512 = "d81fa97e11784c19d42f89c2f433831d007603dd7193cee45fa177e4a6a9c52b384b198586e04a0f7f63cd996fed713322578bde9a8db57e1188854ae5cbe584";
    };
    krypton = pkgs.fetchurl {
      url = "https://cdn.modrinth.com/data/fQEb0iXm/versions/2nI9XGAq/krypton-0.3.3.jar";
      sha512 = "bc716c934419c7aef55d5d421332cfa7714f371d56ccbf99924f7448e2c2948d43c959e2eb4fb76d4f1adea3e6838e46090f2ef0d5e32af7fddce16b8359c45f";
    };
    spark = pkgs.fetchurl {
      url = "https://cdn.modrinth.com/data/l6YH9Als/versions/Sfi1IoBO/spark-1.10.201-fabric.jar";
      sha512 = "8051d46698167b33b3d5ae1bb9441ef4f546654d89807236660ee6f72976700df5cbd2b4720d40b227e73a2cfb13b3158685556344d8037f80ba6a7720864789";
    };
  };
in
{
  services.minecraft-servers = {
    enable = true;
    eula = true;
    inherit dataDir;

    servers.${serverName} = {
      enable = true;
      openFirewall = true;

      # Keep Java 25 override until nix-minecraft picks the right JRE here.
      package = pkgs.fabricServers.fabric-26_4_1.override {
        jre_headless = pkgs.jdk25_headless;
      };

      # Fixed 6G heap leaves RAM for off-heap JVM usage and page cache.
      jvmOpts = lib.concatStringsSep " " [
        "-Xms6G"
        "-Xmx6G"
        "-XX:+UseG1GC"
        "-XX:+ParallelRefProcEnabled"
        "-XX:MaxGCPauseMillis=200"
        "-XX:+UnlockExperimentalVMOptions"
        "-XX:+DisableExplicitGC"
        "-XX:+AlwaysPreTouch"
        "-XX:G1NewSizePercent=30"
        "-XX:G1MaxNewSizePercent=40"
        "-XX:G1HeapRegionSize=8M"
        "-XX:G1ReservePercent=20"
        "-XX:G1HeapWastePercent=5"
        "-XX:G1MixedGCCountTarget=4"
        "-XX:InitiatingHeapOccupancyPercent=15"
        "-XX:G1MixedGCLiveThresholdPercent=90"
        "-XX:G1RSetUpdatingPauseTimePercent=5"
        "-XX:SurvivorRatio=32"
        "-XX:+PerfDisableSharedMem"
        "-XX:MaxTenuringThreshold=1"
      ];

      serverProperties = {
        server-port = 25565;
        motd = "\\u00A7b\\u00A7lnixcraft \\u00A78\\u00BB \\u00A77survival & technical\\n\\u00A78\\u00BB \\u00A77rebuilt, never reinstalled";
        difficulty = "hard";
        gamemode = "survival";
        max-players = 20;
        online-mode = true;
        white-list = true;
        enforce-whitelist = true;
        enforce-secure-profile = true;
        spawn-protection = 0;
        pvp = true;
        view-distance = 10;
        simulation-distance = 10;
        enable-command-block = true;
        # Keep vanilla default explicit; lower values can break redstone chains.
        max-chained-neighbor-updates = 1000000;
        enable-rcon = false;
      };

      # Shared with calliope's server.
      inherit (import ../../../common/minecraft-players.nix) whitelist operators;

      symlinks.mods = pkgs.linkFarmFromDrvs "mods" (lib.attrValues mods);
    };
  };
}
