{ lib, hodix }:
let
  inherit (hodix.lib) mkHodon;
  inherit (import ../lib/options.nix { inherit lib; }) serviceHostName;

  # A service another facts file declares and places, with its own account.
  frobnicate =
    { config, ... }:
    let
      cfg = config.hodon.services.frobnicate;
    in
    {
      options.hodon.services.frobnicate = {
        enable = lib.mkEnableOption "frobnicate";
        hostName = serviceHostName config;
      };
      config.hodon.serviceAccounts."${cfg.hostName}-frobnicate" =
        lib.mkIf cfg.enable
          {
            description = "frobnicate's account on ${cfg.hostName}.";
            consumers = [ cfg.hostName ];
          };
    };
  home = {
    imports = [
      ./home.nix
      frobnicate
    ];
    hodon.users.ada.fullName = "Ada Lovelace";
  };
  # A second NixOS host with nothing on it, so a service can move there.
  shed.hodon.hosts.shed = {
    system = "x86_64-linux";
    interfaces.main.ipv4.address = "10.10.0.10";
  };
  on.hodon.services.frobnicate.enable = true;
  moved = {
    imports = [ shed ];
    hodon.services.frobnicate = {
      enable = true;
      hostName = "shed";
    };
  };

  hodonOf =
    extra:
    (mkHodon {
      modules = [
        home
        extra
      ];
    }).hodon;
  # secrets.nix imports every module the accounts and passwords read.
  failuresOf =
    extra:
    (lib.evalModules {
      modules = [
        ../agnostic-facts/secrets.nix
        home
        extra
      ];
    }).config.hodix.facts.failures;
  fails = needle: extra: lib.any (lib.hasInfix needle) (failuresOf extra);

  hodon = hodonOf on;
in
{
  testAnEnabledServiceDerivesItsAccount = {
    expr = hodon.serviceAccounts."balcony-frobnicate".consumers;
    expected = [ "balcony" ];
  };
  testAnOffServiceHasNoAccount = {
    expr = (hodonOf { }).serviceAccounts;
    expected = { };
  };
  testTheAccountFollowsTheService = {
    expr =
      lib.mapAttrs (_: account: account.consumers)
        (hodonOf moved).serviceAccounts;
    expected = {
      shed-frobnicate = [ "shed" ];
    };
  };
  testAnAccountsPasswordReachesItsConsumersAndTheLdapHost = {
    expr = (hodonOf moved).secrets."shed-frobnicate-ldap-password".consumers;
    expected = [
      "shed"
      "balcony"
    ];
  };
  testTheLdapHostIsListedOnce = {
    expr = hodon.secrets."balcony-frobnicate-ldap-password".consumers;
    expected = [ "balcony" ];
  };
  testAPersonsPasswordReachesTheLdapHostAlone = {
    expr = hodon.secrets."ada-ldap-password".consumers;
    expected = [ "balcony" ];
  };
  testAPasswordIsAPassphraseByDefault = {
    expr = hodon.secrets."ada-ldap-password".generator;
    expected = "long-passphrase";
  };
  testADisabledPersonHasNoPassword = {
    expr =
      (hodonOf { hodon.users.ada.enable = false; }).secrets
        ? "ada-ldap-password";
    expected = false;
  };
  testADisabledAccountHasNoPassword = {
    expr =
      (hodonOf {
        imports = [ moved ];
        hodon.serviceAccounts.shed-frobnicate.enable = false;
      }).secrets
        ? "shed-frobnicate-ldap-password";
    expected = false;
  };
  testNoLdapMeansNoUserPasswords = {
    expr =
      (hodonOf {
        imports = [ on ];
        hodon.services.ldap.enable = false;
      }).secrets
        ? "ada-ldap-password";
    expected = false;
  };
  # The layer that replaces the directory needs something to install.
  testNoLdapLeavesAServiceItsPassword = {
    expr =
      (hodonOf {
        imports = [ moved ];
        hodon.services.ldap.enable = false;
      }).secrets."shed-frobnicate-ldap-password".consumers;
    expected = [ "shed" ];
  };
  # hodix does everything short of running the directory there.
  testAnUnmanagedLdapHostStillHoldsThePasswords = {
    expr =
      (hodonOf {
        imports = [ on ];
        hodon.hosts.clickops-ldap = {
          managed = false;
          interfaces.main.ipv4.address = "10.10.0.30";
        };
        hodon.services.ldap.hostName = "clickops-ldap";
      }).secrets."balcony-frobnicate-ldap-password".consumers;
    expected = [
      "balcony"
      "clickops-ldap"
    ];
  };
  testAHandWrittenSecretHasNoGenerator = {
    expr =
      (hodonOf {
        hodon.secrets.wifi = {
          generator = null;
          consumers = [ "balcony" ];
        };
      }).secrets.wifi;
    expected = {
      generator = null;
      consumers = [ "balcony" ];
    };
  };
  testSecretsArePureData = {
    expr = builtins.fromJSON (builtins.toJSON hodon.secrets) == hodon.secrets;
    expected = true;
  };
  testGoodAccountsHaveNoFailures = {
    expr = failuresOf moved;
    expected = [ ];
  };
  testAnAccountNamedLikeAPersonFails = {
    expr = fails "hodon.serviceAccounts.ada is also a user" {
      hodon.serviceAccounts.ada = { };
    };
    expected = true;
  };
  testAnAccountNameMustBeALabel = {
    expr = fails "hodon.serviceAccounts.Backup" {
      hodon.serviceAccounts.Backup = { };
    };
    expected = true;
  };
  testAnAccountsConsumerMustExist = {
    expr =
      fails
        "hodon.serviceAccounts.backup.consumers names `nope`, which is not in hodon.hosts"
        {
          hodon.serviceAccounts.backup.consumers = [ "nope" ];
        };
    expected = true;
  };
  testASecretsConsumerMustExist = {
    expr =
      fails
        "hodon.secrets.wifi.consumers names `nope`, which is not in hodon.hosts"
        {
          hodon.secrets.wifi.consumers = [ "nope" ];
        };
    expected = true;
  };
  # services.nix reports the LDAP host, so the derived passwords do not.
  testABadLdapHostIsReportedOnce = {
    expr = lib.length (failuresOf {
      imports = [ on ];
      hodon.services.ldap.hostName = "nope";
    });
    expected = 1;
  };
}
