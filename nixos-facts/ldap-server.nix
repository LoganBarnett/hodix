# The facts layer for the LDAP server.  Converts `hodon.users` and
# `hodon.groups` into the accounts and groups.  See docs/user-management.org.
{ config, lib, ... }:
let
  inherit (config) hodon;
  ldap = hodon.services.ldap;
  here = ldap.enable && ldap.hostName == config.hodix.hostName;
  cfg = config.hodix.ldap.server;
  certificate = config.hodix.tls.certificates.${cfg.fqdn};
in
{
  # Declared on every host, so the one serving DNS answers for it.
  hodix.dns.aliases = lib.mkIf ldap.enable { ldap = ldap.hostName; };
  hodix.ldap.server = lib.mkMerge [
    # Where the server is, on every host, so a client reads the same option
    # the server does.
    {
      baseDn = lib.mkDefault (
        lib.concatMapStringsSep "," (label: "dc=${label}") (
          lib.splitString "." hodon.domain
        )
      );
      fqdn = lib.mkDefault "ldap.${hodon.domain}";
    }
    (lib.mkIf here {
      enable = true;
      accounts =
        lib.mapAttrs (name: user: {
          inherit (user) fullName enable;
          managed = false;
          mail = lib.mkDefault [ "${name}@${hodon.domain}" ];
        }) hodon.users
        # A service never changes its own password, so the reconciler keeps it.
        // lib.mapAttrs (name: account: {
          fullName = name;
          inherit (account) description;
          managed = true;
        }) (lib.filterAttrs (_: account: account.enable) hodon.serviceAccounts);
      groups = lib.mapAttrs (_: group: { members = group.allMembers; }) (
        lib.filterAttrs (_: group: group.enable) hodon.groups
      );
      tls = {
        caCertificateFile = lib.mkDefault config.hodix.tls.rootCertificateFile;
        certificateFile = lib.mkDefault certificate.certificateFile;
        keyFile = lib.mkDefault certificate.keyFile;
      };
    })
  ];
  hodix.tls.certificates = lib.mkIf here { ${cfg.fqdn} = { }; };
}
