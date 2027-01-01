# Trusts every host's SSH host key on every host.  A deploy or a remote build
# then reaches a host by name without a prompt, and a host whose key changed
# is refused instead of accepted.  Each entry is a default so a host can still
# override it.
{ config, lib, ... }:
let
  domain = config.hodon.domain;
  known = lib.filterAttrs (_: host: host.sshHostKey != null) config.hodon.hosts;
  aliasNamesOf =
    name:
    map (alias: "${alias}.${domain}") (
      lib.attrNames (
        lib.filterAttrs (_: target: target == name) config.hodix.dns.aliases
      )
    );
  # An address typed in place of a name has to match too.
  addressesOf =
    host:
    lib.filter (address: address != null) (
      map (interface: interface.ipv4.address) (lib.attrValues host.interfaces)
    );
in
{
  config.programs.ssh.knownHosts = lib.mapAttrs' (
    name: host:
    lib.nameValuePair host.fqdn {
      hostNames = lib.mkDefault (
        [
          host.fqdn
          name
        ]
        ++ aliasNamesOf name
        ++ addressesOf host
      );
      publicKey = lib.mkDefault host.sshHostKey;
    }
  ) known;
}
