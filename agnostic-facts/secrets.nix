# The hodon's secrets and the hosts that hold each.  A password is derived
# here for every enabled user and service account.  The LDAP host holds them
# all when hodix runs the directory, since it hashes them.  Without it a
# service keeps its own password, so the layer that replaces the directory has
# something to install, and a user has none.  system-facts/secrets.nix turns
# the ones a host holds into agenix secrets.  See the Secrets section of
# docs/codebase.org.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.hodon;
  ldap = cfg.services.ldap;
  known = name: cfg.hosts ? ${name};
  enabled = lib.filterAttrs (_: entry: entry.enable);

  secretModule = {
    options = {
      generator = mkOption {
        type = types.nullOr types.str;
        default = "long-passphrase";
        description = ''
          The agenix-rekey generator that creates the secret.  Null means a
          person writes it by hand.
        '';
      };
      consumers = mkOption {
        type = types.listOf types.str;
        default = [ ];
        apply = lib.unique;
        example = [ "balcony" ];
        description = "The `hodon.hosts` entries that hold the secret.";
      };
    };
  };

  password =
    name: consumers:
    lib.nameValuePair "${name}-ldap-password" {
      consumers = consumers ++ lib.optional ldap.enable ldap.hostName;
    };
  passwords =
    lib.optionalAttrs ldap.enable (
      lib.mapAttrs' (name: _: password name [ ]) (enabled cfg.users)
    )
    // lib.mapAttrs' (name: account: password name account.consumers) (
      enabled cfg.serviceAccounts
    );

  # The default host and the LDAP host are reported once elsewhere, so they
  # are skipped here.
  unknownConsumers =
    name: consumers:
    map
      (
        consumer:
        "hodon.secrets.${name}.consumers names `${
          consumer
        }`, which is not in hodon.hosts."
      )
      (
        lib.filter (
          consumer:
          consumer != cfg.defaultHostName
          && consumer != ldap.hostName
          && !known consumer
        ) consumers
      );
  failures = lib.concatLists (
    lib.mapAttrsToList (
      name: secret: unknownConsumers name secret.consumers
    ) cfg.secrets
  );
in
{
  imports = [
    ./service-accounts.nix
    ../agnostic-modules/services.nix
  ];

  options.hodon.secrets = mkOption {
    type = types.attrsOf (types.submodule secretModule);
    default = { };
    example = {
      wifi = {
        generator = null;
        consumers = [ "balcony" ];
      };
    };
    description = ''
      The hodon's secrets, by name, and the hosts that hold each.  A user's or
      service account's password is derived and never written here.
    '';
  };

  config = {
    hodon.secrets = passwords;
    hodix.facts.failures = failures;
  };
}
