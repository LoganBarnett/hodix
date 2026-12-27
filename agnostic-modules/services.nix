# Where each service runs.  A service is on and at `hodon.defaultHostName`
# unless its own facts say otherwise.  See the Services section of USAGE.org.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  inherit (import ../lib/options.nix { inherit lib; })
    ipv4Address
    serviceHostName
    ;
  cfg = config.hodon;
  known = name: cfg.hosts ? ${name};

  # What every core service declares.  A core service is on unless the facts
  # say otherwise.
  core = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether hodix runs the service.  hodix runs it at `hostName` when that
        host is one hodix manages, and does everything short of running it
        otherwise.  False steps hodix aside so another layer can take the
        service's place, and `hostName` stays as the reference that layer
        reads.
      '';
    };
    hostName = serviceHostName config;
  };

  # A service without a `hostName` is placed some other way, so only the ones
  # that have one are checked.
  serviceFailures =
    name: service:
    lib.optional
      (
        service ? hostName
        && service.hostName != cfg.defaultHostName
        && !known service.hostName
      )
      "hodon.services.${name}.hostName names `${
        service.hostName
      }`, which is not in hodon.hosts.";

  # Leases name the resolver and come from a fixed address, so both hosts
  # need one.  An unknown host is reported by serviceFailures instead.
  networkFailures =
    let
      inherit (cfg.services) dhcp dns;
      addressless = name: known name && cfg.hosts.${name}.ipv4.address == null;
    in
    lib.optional (dhcp.enable && addressless dhcp.hostName)
      "hodon.services.dhcp is at `${
        dhcp.hostName
      }`, which has no fixed address."
    ++
      lib.optional (dhcp.enable && dns.enable && addressless dns.hostName)
        "hodon.services.dns is at `${
          dns.hostName
        }`, which has no fixed address, so DHCP cannot hand it out.";

  # A profile is spelled out into list groups before blocky sees it, so every
  # name has to resolve here.
  blockingFailures =
    let
      inherit (cfg.services.dns) blocking;
      path = "hodon.services.dns.blocking";
      unknownGroups = lib.filter (group: !(blocking.lists ? ${group}));
      unknownProfiles = lib.filter (profile: !(blocking.profiles ? ${profile}));
    in
    lib.optional (!(blocking.profiles ? default))
      "${
        path
      }.profiles has no `default`, which every device the facts do not name gets."
    ++ lib.concatLists (
      lib.mapAttrsToList (
        profile: groups:
        map (
          group:
          "${path}.profiles.${profile} names `${group}`, which is not in ${
            path
          }.lists."
        ) (unknownGroups groups)
      ) blocking.profiles
    )
    ++ map (
      group:
      "${path}.allowlists.${group} is not in ${
        path
      }.lists, so it would refuse every other name."
    ) (unknownGroups (lib.attrNames blocking.allowlists))
    ++ lib.concatLists (
      lib.mapAttrsToList (
        name: host:
        map (
          profile:
          "hodon.hosts.${name}.blockProfiles names `${
            profile
          }`, which is not in ${path}.profiles."
        ) (unknownProfiles host.blockProfiles)
      ) cfg.hosts
    );
in
{
  imports = [ ./facts.nix ];

  options.hodon.services = {
    dhcp = {
      inherit (core) enable hostName;
    };
    dns = {
      inherit (core) enable hostName;
      upstream = mkOption {
        type = types.listOf ipv4Address;
        default = [ ];
        example = [ "9.9.9.9" ];
        description = ''
          The resolvers the hodon's DNS forwards outside names to.  Empty
          means it resolves them itself from the root servers down, so no
          public resolver sees the hodon's queries.
        '';
      };
      blocking = {
        lists = mkOption {
          type = types.attrsOf (types.listOf types.str);
          default = {
            ads = [
              "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"
              "https://big.oisd.nl/domainswild"
              "https://blocklistproject.github.io/Lists/ads.txt"
              "https://blocklistproject.github.io/Lists/tracking.txt"
            ];
            adult = [ "https://blocklistproject.github.io/Lists/porn.txt" ];
            malware = [
              "https://blocklistproject.github.io/Lists/abuse.txt"
              "https://blocklistproject.github.io/Lists/crypto.txt"
              "https://blocklistproject.github.io/Lists/fraud.txt"
              "https://blocklistproject.github.io/Lists/phishing.txt"
              "https://blocklistproject.github.io/Lists/piracy.txt"
              "https://blocklistproject.github.io/Lists/ransomware.txt"
              "https://blocklistproject.github.io/Lists/scam.txt"
            ];
            social = [
              "https://raw.githubusercontent.com/StevenBlack/hosts/master/alternates/social-only/hosts"
            ];
          };
          description = ''
            Groups of domains the hodon's DNS refuses.  Each source is the URL
            of a hosts file or a list of domains.  `profiles` says which hosts
            a group applies to.
          '';
        };
        allowlists = mkOption {
          type = types.attrsOf (types.listOf types.str);
          default = {
            ads = [
              "https://raw.githubusercontent.com/ShadowWhisperer/BlockLists/master/Whitelists/Whitelist"
            ];
          };
          description = ''
            Domains a group answers although one of its sources lists them.
            The default rescues names the `ads` sources are known to get
            wrong.  A group here must also be in `lists`, since blocky refuses
            every other name for a group that only allows.
          '';
        };
        profiles = mkOption {
          type = types.attrsOf (types.listOf types.str);
          default = {
            default = [
              "ads"
              "adult"
              "malware"
            ];
            adult = [
              "ads"
              "malware"
            ];
            child = [
              "ads"
              "adult"
              "malware"
              "social"
            ];
            unrestricted = [ ];
          };
          description = ''
            Named sets of `lists` groups.  A host's `blockProfiles` names
            them.  `default` applies to a device the facts do not name, so it
            is required.  An empty set refuses nothing.
          '';
        };
      };
    };
    ldap = {
      inherit (core) enable hostName;
    };
  };

  config.hodix.facts.failures =
    lib.concatLists (lib.mapAttrsToList serviceFailures cfg.services)
    ++ networkFailures
    ++ blockingFailures;
}
