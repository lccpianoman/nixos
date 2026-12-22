{ config, pkgs, lib, ... }:

# qBittorrent, and only qBittorrent, routed through a TorGuard WireGuard
# tunnel (wg-qb).
#
# The tunnel is deliberately inert: secrets/calliope/wg-qb.conf carries
# `Table = off`, so wg-quick brings the interface up without installing any
# route or rule. Left to itself, nothing on this host would use it. That is
# the point: the provider's stock config has `AllowedIPs = 0.0.0.0/0` and no
# Table line, which makes wg-quick install a host-wide default route and drag
# every service onto the VPN. It also breaks inbound Seerr outright: Cloudflare
# connects on eno1, and Caddy's reply to a public address would egress via
# wg-qb instead, so the reply never arrives. The config must likewise carry no
# `DNS =` line, because wg-quick's set_dns runs `resolvconf -x` and would make
# the provider's resolver the whole box's only resolver.
#
# So this module does the routing itself, scoped to one uid:
#   1. A `uidrange` policy rule sends everything owned by the qbittorrent uid
#      to a table whose only route is the tunnel.
#   2. A private /etc/resolv.conf gives the service the VPN's resolver, so its
#      tracker lookups travel the tunnel instead of leaking to the LAN router.
#   3. The filter kill switch REJECTs anything from that uid that still tries
#      to leave by another interface.
#
# (3) is what makes (1) safe to get wrong. If the rule or route is ever
# missing, qBittorrent's packets fall back to eno1 and are rejected, so the
# failure mode is an outage, never a leak.
#
# This deliberately keys on the uid rather than on an fwmark set in mangle
# OUTPUT, which is the obvious approach and is subtly broken. A mark is only
# applied as the packet is transmitted, long after connect() has already
# chosen a route and pinned the socket's source address to eno1's. The
# subsequent reroute moves the packet to wg-qb but keeps that stale source,
# which the kernel then refuses, so the packet falls back to eno1 and is
# rejected. It worked for libtorrent's own sockets only because those are
# explicitly bound to wg-qb (Session\Interface below) and so had the right
# source all along, while everything unbound, DNS lookups most importantly,
# was silently rejected. A uid rule is consulted during the *original* route
# lookup, so source selection is correct from the start and no reroute,
# marking or address rewriting is involved.

let
  # The port TorGuard forwards for this account, TCP and UDP. If that
  # assignment ever changes, this is the one place to change it: the firewall
  # hole on wg-qb below is derived from it. Outbound torrenting works
  # regardless; a mismatch only costs inbound peers.
  torrentPort = 47278;

  # Routing table holding the tunnel's default route, selected by the uid rule.
  routeTable = 51820;

  # Pinned so the routing rule can name it. The module leaves this to dynamic
  # allocation, which would silently stop matching if it ever shifted, and a
  # rule that no longer matches means qBittorrent is cut off by the kill
  # switch. 996 is what it already holds, so pinning changes nothing on disk.
  qbtUid = 996;

  # Global download cap, in Mbps. eno1 negotiates 1 Gbps and the ISP can fill
  # it, so an uncapped grab (three season packs at once ran at ~900 Mbps on
  # 2026-12-21) saturates the router's port into this host. Hundreds of peer
  # connections then crowd out every LAN client's inbound packets: the
  # Shield's direct-play stream lost its ACKs and progress reports for ~50 s
  # and Plex dropped it, while WAN viewers carried on. 600 leaves roughly a
  # third of the link free for Plex, the WebUI and everything else.
  dlCapMbps = 600;

  # The mark WireGuard stamps on its own *encrypted* packets, set with
  # `wg set wg-qb fwmark` below, and the reason the kill switch has an
  # exemption for it.
  #
  # Every packet qBittorrent sends crosses the OUTPUT chain twice: once as
  # plaintext routed to wg-qb, then again as the encrypted outer UDP packet
  # addressed to the VPN endpoint and routed out eno1. WireGuard does not
  # orphan the skb in between, so that outer packet still carries uid 996,
  # and a naive per-uid kill switch rejects the tunnel's own traffic. The
  # symptom is unmistakable once you know it: the ACCEPT and REJECT counters
  # stay exactly equal, because each accepted inner packet produces one
  # rejected outer packet. Nothing reaches the VPN, while root and other
  # users can use the tunnel perfectly.
  #
  # Marking is the fix rather than, say, punching a hole for UDP to the
  # endpoint: the mark identifies WireGuard's output precisely and survives
  # the endpoint or port changing with a new provider config.
  wgFwMark = 51821;

  # From TorGuard's config, where it arrived as the `DNS =` line removed
  # above. A public resolver rather than a tunnel-internal one, so it is
  # reachable over the tunnel like any other destination.
  vpnDns = "8.8.8.8";

  uidRule = "uidrange ${toString qbtUid}-${toString qbtUid} lookup ${toString routeTable}";

  vpnRouting = pkgs.writeShellScript "qbittorrent-vpn-routing" ''
    set -eu
    ip="${pkgs.iproute2}/bin/ip"
    # Tag WireGuard's encrypted output so the kill switch can tell it apart
    # from qBittorrent's own traffic. No `ip rule` matches this mark; it is
    # purely a label for the firewall.
    ${pkgs.wireguard-tools}/bin/wg set wg-qb fwmark ${toString wgFwMark}
    # `replace` and the del/add pair keep this idempotent across restarts.
    $ip route replace default dev wg-qb table ${toString routeTable}
    $ip rule del ${uidRule} 2>/dev/null || true
    $ip rule add ${uidRule}
  '';

  vpnRoutingStop = pkgs.writeShellScript "qbittorrent-vpn-routing-stop" ''
    ip="${pkgs.iproute2}/bin/ip"
    $ip rule del ${uidRule} 2>/dev/null || true
    $ip route del default dev wg-qb table ${toString routeTable} 2>/dev/null || true
  '';
in
{
  # The provider-issued tunnel, kept whole as one secret because the key,
  # address and endpoint arrive together. Committed as a REPLACE_ME
  # placeholder (see docs/calliope-media.md), so until it is real wg-qb
  # fails to start and qBittorrent, which bindsTo it, stays down.
  # restartUnits is what makes editing this secret take effect: the unit text
  # does not change when only the secret's contents do, so without it a
  # rebuild writes the new config to /run/secrets and leaves the tunnel
  # running on the old one. All three are listed because the tunnel's
  # dependents have to come back up with it; systemd orders them by their
  # own After=.
  sops.secrets."wg-qb.conf" = {
    sopsFile = ../../secrets/calliope/wg-qb.conf;
    format   = "binary";
    restartUnits = [
      "wg-quick-wg-qb.service"
      "qbittorrent-vpn-routing.service"
      "qbittorrent.service"
    ];
  };

  networking.wg-quick.interfaces.wg-qb = {
    configFile = config.sops.secrets."wg-qb.conf".path;
  };

  # The module's stop reads a copy in the unit's private /tmp, which a systemd
  # re-exec mid-rebuild lost; the failed stop stranded wg-qb and the restart
  # then hit "already exists". Re-copy before `down`, fall back to deleting the
  # link, and clear any leftover before `up`.
  systemd.services.wg-quick-wg-qb = {
    preStart = ''
      ${pkgs.iproute2}/bin/ip link delete wg-qb 2>/dev/null || true
    '';
    preStop = lib.mkForce ''
      cp ${config.sops.secrets."wg-qb.conf".path} /tmp/wg-qb.conf || true
      wg-quick down /tmp/wg-qb.conf || ${pkgs.iproute2}/bin/ip link delete wg-qb 2>/dev/null || true
    '';
  };

  # Only this service resolves through the VPN; the host keeps its own
  # resolv.conf. /etc/resolv.conf is a regular file here, not a symlink, so the
  # bind below lands on the file itself and stays inside the unit's private
  # mount namespace.
  environment.etc."qbittorrent/resolv.conf".text = ''
    nameserver ${vpnDns}
  '';

  users.users.qbittorrent.uid = qbtUid;

  services.qbittorrent = {
    enable = true;
    group = "media";
    webuiPort = 8090;
    torrentingPort = torrentPort;

    # The module reinstalls this file over qBittorrent.conf on EVERY start:
    # the config is fully declarative, and anything changed in the WebUI
    # options dialog is silently reverted at the next restart. Make settings
    # changes here, not there. (Torrents, categories and RSS state live in
    # separate files and are unaffected.)
    serverConfig = {
      LegalNotice.Accepted = true;
      BitTorrent.Session = {
        # Binds libtorrent's sockets to the tunnel, which also gives them the
        # right source address. These are the qBittorrent 5.x keys; the old
        # Preferences\Connection\InterfaceName location is dead.
        Interface       = "wg-qb";
        InterfaceName   = "wg-qb";
        DefaultSavePath = "/srv/media/downloads/complete";
        TempPath        = "/srv/media/downloads/incomplete";
        TempPathEnabled = true;

        # Automatic mode, so the *arrs' categories land in complete/<category>,
        # and relocate on any save-path change (TRaSH).
        DisableAutoTMMByDefault = false;
        DisableAutoTMMTriggers = {
          CategorySavePathChanged = false;
          DefaultSavePathChanged  = false;
        };

        # libtorrent 2.0 defaults to mmap, which on ZFS double-caches every
        # piece in the page cache and the ARC.
        DiskIOType = "Posix";

        # See dlCapMbps. qBittorrent takes KiB/s. Counting protocol overhead
        # makes the cap track what actually crosses the wire (WireGuard's
        # own few percent still come on top).
        GlobalDLSpeedLimit      = dlCapMbps * 1000 * 1000 / 8 / 1024;
        IncludeOverheadInLimits = true;
      };
      # UPnP/NAT-PMP is pointless here: the port is forwarded by TorGuard.
      Network.PortForwardingEnabled = false;
      Preferences.WebUI = {
        # Localhost-only; Caddy is the only client, and reaches it over lo.
        Address       = "127.0.0.1";
        ServerDomains = "qb.jukeluke.com";

        # No login prompt. Caddy connects from 127.0.0.1, so whitelisting
        # that single address bypasses auth for every request it proxies,
        # which is all of them, the WebUI being bound to loopback.
        #
        # Deliberately NOT LocalHostAuth, the option usually cited for this:
        # it was removed in qBittorrent 5.x. The 5.2.2 binary has no such
        # symbol while it does still carry the AuthSubnetWhitelist setters,
        # so setting it would be silently ignored and the prompt would stay.
        #
        # Access control is therefore entirely the LAN guard on this vhost
        # in caddy.nix. Worth being clear what that grants, because it is
        # more than it looks: the WebUI can set a "run external program on
        # torrent completion", so reaching it is equivalent to running code
        # as the qbittorrent user, which can write the whole media library.
        AuthSubnetWhitelistEnabled = true;
        AuthSubnetWhitelist        = "127.0.0.1/32";
      };
    };
  };

  # MASQUERADE is kept as a safety net rather than a necessity: the uid rule
  # already gets source selection right, so this is a no-op in the normal
  # case and only rewrites an address that somehow arrived wrong. Cheap
  # insurance against the exact failure the fwmark approach had.
  #
  # No IPv6 equivalent on purpose: TorGuard issues a v4-only tunnel
  # (AllowedIPs is 0.0.0.0/0, with no ::/0), so there is nowhere for v6 to go
  # and the ip6tables REJECT below is the whole v6 policy.
  networking.firewall.extraCommands = lib.mkAfter ''
    iptables -t nat    -C POSTROUTING -o wg-qb -j MASQUERADE 2>/dev/null || iptables -t nat    -A POSTROUTING -o wg-qb -j MASQUERADE

    # Exempt the tunnel from reverse-path filtering, which is strict here
    # (networking.firewall.checkReversePath defaults to true == "strict").
    # Packets arriving on wg-qb are unmarked, so NixOS's `rpfilter --validmark`
    # test resolves their source through the main table, finds eno1, sees a
    # different interface and drops them. That would kill not just inbound
    # peers but every reply to qBittorrent's own connections, making the
    # tunnel silently useless. A full-tunnel setup never hits this because its
    # default route points at the interface; ours deliberately does not.
    #
    # Safe to skip the test here: WireGuard has already authenticated every
    # packet on this interface against the peer's key, and AllowedIPs lets
    # that peer carry any source. Strict filtering stays on eno1, which is
    # where spoofing could actually come from. Inserted at the head because
    # the chain ends in -j DROP, and re-inserted on every firewall reload
    # because the chain is rebuilt each time.
    iptables -t mangle -C nixos-fw-rpfilter -i wg-qb -j RETURN 2>/dev/null || iptables -t mangle -I nixos-fw-rpfilter -i wg-qb -j RETURN 2>/dev/null || true

    iptables  -C OUTPUT -m owner --uid-owner qbittorrent -o lo    -j ACCEPT 2>/dev/null || iptables  -A OUTPUT -m owner --uid-owner qbittorrent -o lo    -j ACCEPT
    iptables  -C OUTPUT -m owner --uid-owner qbittorrent -o wg-qb -j ACCEPT 2>/dev/null || iptables  -A OUTPUT -m owner --uid-owner qbittorrent -o wg-qb -j ACCEPT
    # The tunnel's own encrypted output, which still carries uid 996; see
    # wgFwMark above. Without this the kill switch strangles the tunnel.
    iptables  -C OUTPUT -m owner --uid-owner qbittorrent -m mark --mark ${toString wgFwMark} -j ACCEPT 2>/dev/null || iptables  -A OUTPUT -m owner --uid-owner qbittorrent -m mark --mark ${toString wgFwMark} -j ACCEPT
    iptables  -C OUTPUT -m owner --uid-owner qbittorrent          -j REJECT 2>/dev/null || iptables  -A OUTPUT -m owner --uid-owner qbittorrent          -j REJECT
    ip6tables -C OUTPUT -m owner --uid-owner qbittorrent -o lo    -j ACCEPT 2>/dev/null || ip6tables -A OUTPUT -m owner --uid-owner qbittorrent -o lo    -j ACCEPT
    ip6tables -C OUTPUT -m owner --uid-owner qbittorrent          -j REJECT 2>/dev/null || ip6tables -A OUTPUT -m owner --uid-owner qbittorrent          -j REJECT
  '';

  networking.firewall.extraStopCommands = lib.mkAfter ''
    iptables -t nat    -D POSTROUTING -o wg-qb -j MASQUERADE 2>/dev/null || true
    iptables -t mangle -D nixos-fw-rpfilter -i wg-qb -j RETURN 2>/dev/null || true

    iptables  -D OUTPUT -m owner --uid-owner qbittorrent -o lo    -j ACCEPT 2>/dev/null || true
    iptables  -D OUTPUT -m owner --uid-owner qbittorrent -o wg-qb -j ACCEPT 2>/dev/null || true
    iptables  -D OUTPUT -m owner --uid-owner qbittorrent -m mark --mark ${toString wgFwMark} -j ACCEPT 2>/dev/null || true
    iptables  -D OUTPUT -m owner --uid-owner qbittorrent          -j REJECT 2>/dev/null || true
    ip6tables -D OUTPUT -m owner --uid-owner qbittorrent -o lo    -j ACCEPT 2>/dev/null || true
    ip6tables -D OUTPUT -m owner --uid-owner qbittorrent          -j REJECT 2>/dev/null || true
  '';

  # Incoming peers arrive through the tunnel, never on eno1, so the hole is
  # scoped to wg-qb.
  networking.firewall.interfaces."wg-qb" = {
    allowedTCPPorts = [ torrentPort ];
    allowedUDPPorts = [ torrentPort ];
  };

  # Separate unit rather than an ExecStartPost on wg-quick: the rule and route
  # need the interface to exist, and keeping them here makes a failure visible
  # as its own failed unit instead of a cascade.
  systemd.services.qbittorrent-vpn-routing = {
    description = "Policy route qBittorrent's traffic into wg-qb";
    after      = [ "wg-quick-wg-qb.service" ];
    bindsTo    = [ "wg-quick-wg-qb.service" ];
    # partOf as well as bindsTo: bindsTo stops this when the tunnel stops but
    # does not bring it back, so `systemctl restart wg-quick-wg-qb` alone
    # would leave the rule and route uninstalled.
    partOf     = [ "wg-quick-wg-qb.service" ];
    requiredBy = [ "qbittorrent.service" ];
    before     = [ "qbittorrent.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = vpnRouting;
      ExecStop  = vpnRoutingStop;
    };
  };

  systemd.services.qbittorrent = {
    wants   = [ "wg-quick-wg-qb.service" ];
    after   = [ "wg-quick-wg-qb.service" ];
    bindsTo = [ "wg-quick-wg-qb.service" ];
    partOf  = [ "wg-quick-wg-qb.service" ];
    unitConfig.RequiresMountsFor = [ "/srv/media/downloads" ];
    serviceConfig = {
      BindReadOnlyPaths = [ "/etc/qbittorrent/resolv.conf:/etc/resolv.conf" ];
      # Group-writable, so the media group can manage what this creates.
      UMask = "0002";
    };
  };
}
