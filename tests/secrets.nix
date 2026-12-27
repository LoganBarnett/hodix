{
  lib,
  nix-darwin,
  nixpkgs,
  hodix,
}:
let
  home = hodix.lib.mkHodon { modules = [ ./home.nix ]; };
  settings.hodix.secrets = {
    # A directory on disk, since the modules read fixed paths under it.
    directory = ./fixtures;
    masterIdentities = [
      {
        identity = ./fixtures/master.age;
        pubkey = ./fixtures/master.pub;
      }
    ];
  };
  nixos =
    extra:
    (nixpkgs.lib.nixosSystem {
      specialArgs = hodix.lib.specialArgs;
      modules = [
        hodix.nixosModules.default
        ../system-facts/host.nix
        ../system-facts/secrets.nix
        (home.forHost "balcony")
        settings
        { system.stateVersion = "26.05"; }
        extra
      ];
    }).config;
  darwin =
    extra:
    (nix-darwin.lib.darwinSystem {
      specialArgs = hodix.lib.specialArgs;
      modules = [
        hodix.darwinModules.default
        ../system-facts/host.nix
        ../system-facts/secrets.nix
        (home.forHost "patio")
        settings
        extra
      ];
    }).config;
  balcony = nixos { };
  patio = darwin { };
  # A flake's `self.outPath` is a store path string with context, so the
  # fixture is one too.
  flakeRoot = "${./.}";
  # A hodon that leaves every secrets setting to its default.
  defaults =
    (nixpkgs.lib.nixosSystem {
      specialArgs = hodix.lib.specialArgs;
      modules = [
        hodix.nixosModules.default
        ../system-facts/host.nix
        ../system-facts/secrets.nix
        (
          (hodix.lib.mkHodon {
            modules = [ ./home.nix ];
            self.outPath = flakeRoot;
          }).forHost
            "balcony"
        )
        { system.stateVersion = "26.05"; }
      ];
    }).config;
  failedAssertions =
    configuration:
    map (entry: entry.message) (
      lib.filter (entry: !entry.assertion) configuration.assertions
    );
  # A hodon whose default host has no key, since a host cannot unset a fact
  # itself.
  keylessHome = hodix.lib.mkHodon {
    modules = [
      ./home.nix
      { hodon.hosts.balcony.sshHostKey = lib.mkForce null; }
    ];
  };
  keyless =
    extra:
    (nixpkgs.lib.nixosSystem {
      specialArgs = hodix.lib.specialArgs;
      modules = [
        hodix.nixosModules.default
        ../system-facts/host.nix
        ../system-facts/secrets.nix
        (keylessHome.forHost "balcony")
        settings
        { system.stateVersion = "26.05"; }
        extra
      ];
    }).config;
  # One secret, for the keyless host to hold.
  example.age.secrets.example = { };
  # A hodon with one person and one hand-written secret two hosts hold.
  holdingHome = hodix.lib.mkHodon {
    modules = [
      ./home.nix
      {
        hodon.users.ada.fullName = "Ada Lovelace";
        hodon.secrets.wifi = {
          generator = null;
          consumers = [
            "balcony"
            "patio"
          ];
        };
      }
    ];
  };
  holdingBalcony =
    (nixpkgs.lib.nixosSystem {
      specialArgs = hodix.lib.specialArgs;
      modules = [
        hodix.nixosModules.default
        ../system-facts/host.nix
        ../system-facts/secrets.nix
        (holdingHome.forHost "balcony")
        settings
        { system.stateVersion = "26.05"; }
      ];
    }).config;
  holdingPatio =
    (nix-darwin.lib.darwinSystem {
      specialArgs = hodix.lib.specialArgs;
      modules = [
        hodix.darwinModules.default
        ../system-facts/host.nix
        ../system-facts/secrets.nix
        (holdingHome.forHost "patio")
        settings
      ];
    }).config;
in
{
  testAConsumerHoldsTheSecret = {
    expr = holdingBalcony.age.secrets ? wifi;
    expected = true;
  };
  testADarwinConsumerHoldsTheSecret = {
    expr = holdingPatio.age.secrets ? wifi;
    expected = true;
  };
  testAHandWrittenSecretHasNoGenerator = {
    expr = holdingBalcony.age.secrets.wifi.generator;
    expected = null;
  };
  testAPasswordReachesTheLdapHost = {
    expr = {
      inherit (holdingBalcony.age.secrets."ada-ldap-password") shared;
      script = holdingBalcony.age.secrets."ada-ldap-password".generator.script;
    };
    expected = {
      shared = true;
      script = "long-passphrase";
    };
  };
  testAPasswordStaysOffEveryOtherHost = {
    expr = holdingPatio.age.secrets ? "ada-ldap-password";
    expected = false;
  };
  testRekeyedSecretsAreStoredPerHost = {
    expr = toString balcony.age.rekey.localStorageDir;
    expected = toString (./fixtures + "/rekeyed/balcony");
  };
  testGeneratedSecretsHaveTheirOwnDirectory = {
    expr = toString balcony.age.rekey.generatedSecretsDir;
    expected = toString (./fixtures + "/generated");
  };
  testHandWrittenSecretsAreIssued = {
    expr = toString balcony.age.rekey.secretsDir;
    expected = toString (./fixtures + "/issued");
  };
  testTheDirectoryDefaultsToSecretsUnderTheFlake = {
    expr = toString defaults.hodix.secrets.directory;
    expected = flakeRoot + "/secrets";
  };
  testTheMasterIdentityDefaultsToTheDirectory = {
    expr = map (
      identity: toString identity.identity
    ) defaults.age.rekey.masterIdentities;
    expected = [ (flakeRoot + "/secrets/master.age") ];
  };
  testAManagedHostGeneratesItsHostKey = {
    expr = {
      inherit (balcony.age.secrets."balcony-ssh-host-key") intermediary;
      script = balcony.age.secrets."balcony-ssh-host-key".generator.script;
    };
    expected = {
      intermediary = true;
      script = "ssh-ed25519-with-pub";
    };
  };
  # The fixtures hold a generated key for balcony, and this hodon states none.
  testTheHostKeyDefaultsToTheGeneratedOne = {
    expr =
      (hodix.lib.mkHodon {
        modules = [
          {
            hodon = {
              name = "home";
              defaultHostName = "balcony";
              hosts.balcony.system = "x86_64-linux";
              # The host has no address, so the network services are off.
              services = {
                dhcp.enable = false;
                dns.enable = false;
              };
            };
            hodix.secrets.directory = ./fixtures/with-root;
          }
        ];
      }).hodon.hosts.balcony.sshHostKey;
    expected =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJabRtUihDjJ+AiWalAI+UwL5Wva+0jfiDui5pt7tGxb balcony-ssh-host-key";
  };
  testAnAbsentMasterPubkeyIsNull = {
    expr = map (identity: identity.pubkey) defaults.age.rekey.masterIdentities;
    expected = [ null ];
  };
  testSecretsAreStoredInTheRepository = {
    expr = balcony.age.rekey.storageMode;
    expected = "local";
  };
  testTheHostKeyIsTheRecipient = {
    expr = balcony.age.rekey.hostPubkey;
    expected = home.hodon.hosts.balcony.sshHostKey;
  };
  testMasterIdentitiesCarryOver = {
    expr = map (identity: identity.identity) balcony.age.rekey.masterIdentities;
    expected = [ (toString ./fixtures/master.age) ];
  };
  testGeneratorsAreAvailable = {
    expr = balcony.age.generators ? tls-ca-root;
    expected = true;
  };
  testAHostWithoutAKeyCannotHoldASecret = {
    expr = lib.any (lib.hasInfix "sshHostKey") (
      failedAssertions (keyless example)
    );
    expected = true;
  };
  testAnIntermediaryNeedsNoHostKey = {
    expr = lib.any (lib.hasInfix "sshHostKey") (
      failedAssertions (keyless {
        imports = [ example ];
        age.secrets.example.intermediary = true;
      })
    );
    expected = false;
  };
  testTheDirectoryIsRequired = {
    expr = lib.any (lib.hasInfix "hodix.secrets.directory") (
      failedAssertions (nixos {
        hodix.secrets.directory = lib.mkForce null;
      })
    );
    expected = true;
  };
  testDarwinRekeyedSecretsAreStoredPerHost = {
    expr = toString patio.age.rekey.localStorageDir;
    expected = toString (./fixtures + "/rekeyed/patio");
  };
  testDarwinHostKeyIsTheRecipient = {
    expr = patio.age.rekey.hostPubkey;
    expected = home.hodon.hosts.patio.sshHostKey;
  };
}
