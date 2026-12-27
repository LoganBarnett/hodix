# The accounts services bind with.  A service's own facts file derives its
# account from the host the facts place the service at, so the account follows
# the service.  See the Service Accounts section of docs/codebase.org.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  inherit (import ../lib/options.nix { inherit lib; })
    derived
    notLabel
    notLabels
    ;
  cfg = config.hodon;
  known = name: cfg.hosts ? ${name};

  accountModule =
    { name, ... }:
    {
      options = {
        name = derived {
          type = types.str;
          description = "The account's name.  It is the attribute name.";
          value = name;
        };
        enable = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Whether the account exists.  A disabled account has no LDAP entry
            and no password secret.
          '';
        };
        description = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "Nextcloud's account on shed.";
          description = "What the account is for.  Null omits it from LDAP.";
        };
        consumers = mkOption {
          type = types.listOf types.str;
          default = [ ];
          apply = lib.unique;
          example = [ "shed" ];
          description = ''
            The `hodon.hosts` entries that read the account's password.  The
            LDAP host is added on its own.
          '';
        };
      };
    };

  # A bad default host is reported once by facts.nix, so it is skipped here.
  unknownConsumers =
    path: consumers:
    map
      (
        consumer:
        "${path}.consumers names `${consumer}`, which is not in hodon.hosts."
      )
      (
        lib.filter (
          consumer: consumer != cfg.defaultHostName && !known consumer
        ) consumers
      );

  failures = lib.concatLists [
    (map (name: "hodon.serviceAccounts.${name}: ${notLabel name}") (
      notLabels (lib.attrNames cfg.serviceAccounts)
    ))
    # The two would merge into one LDAP entry and one password.
    (map
      (
        name:
        "hodon.serviceAccounts.${
          name
        } is also a user, and an account is one or the other."
      )
      (
        lib.filter (name: cfg.users ? ${name}) (
          lib.attrNames cfg.serviceAccounts
        )
      )
    )
    (lib.concatLists (
      lib.mapAttrsToList (
        name: account:
        unknownConsumers "hodon.serviceAccounts.${name}" account.consumers
      ) cfg.serviceAccounts
    ))
  ];
in
{
  imports = [ ../agnostic-modules/identity.nix ];

  options.hodon.serviceAccounts = mkOption {
    type = types.attrsOf (types.submodule accountModule);
    default = { };
    example = {
      shed-nextcloud.consumers = [ "shed" ];
    };
    description = ''
      The hodon's service accounts, by name.  Names are lower-case DNS labels.
      A service's facts file derives its account from the host the facts place
      the service at, so nobody writes one by hand.
    '';
  };

  config.hodix.facts.failures = failures;
}
