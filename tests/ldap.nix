{
  lib,
  nixpkgs,
  hodix,
}:
let
  home = hodix.lib.mkHodon {
    modules = [
      ./home.nix
      {
        hodon = {
          users = {
            ada.fullName = "Ada Lovelace";
            barbara.fullName = "Barbara Liskov";
          };
          groups = {
            family.members = [
              "ada"
              "barbara"
            ];
            nextcloud-admins.members = [ "ada" ];
            nextcloud-users.groups = [ "nextcloud-admins" ];
            nobody-yet = { };
          };
        };
      }
    ];
  };
  settings.hodix = {
    secrets = {
      # A directory on disk, since the modules read fixed paths under it.
      directory = ./fixtures/with-root;
      masterIdentities = [
        {
          identity = ./fixtures/master.age;
          pubkey = ./fixtures/master.pub;
        }
      ];
    };
    tls.root.subject = {
      country = "US";
      state = "Oregon";
      location = "Portland";
    };
    ldap.server = {
      accounts.nextcloud-service = {
        fullName = "nextcloud-service";
        description = "Nextcloud bind account.";
        group = "nextcloud";
      };
      groups.nextcloud-users.description = "People who can use Nextcloud.";
    };
  };
  nixos =
    extra:
    (nixpkgs.lib.nixosSystem {
      specialArgs = hodix.lib.specialArgs;
      modules = [
        hodix.nixosModules.default
        ../system-facts/host.nix
        ../system-facts/secrets.nix
        ../system-facts/tls.nix
        ../nixos-facts/ldap-server.nix
        (home.forHost "balcony")
        settings
        { system.stateVersion = "26.05"; }
        extra
      ];
    }).config;
  balcony = nixos { };
  # balcony under different facts, with the LDAP server placed elsewhere.
  balconyWith =
    facts:
    (nixpkgs.lib.nixosSystem {
      specialArgs = hodix.lib.specialArgs;
      modules = [
        hodix.nixosModules.default
        ../system-facts/host.nix
        ../system-facts/secrets.nix
        ../system-facts/tls.nix
        ../nixos-facts/ldap-server.nix
        (
          (hodix.lib.mkHodon {
            modules = [
              ./home.nix
              facts
            ];
          }).forHost
            "balcony"
        )
        settings
        { system.stateVersion = "26.05"; }
      ];
    }).config;
  suffix = "dc=home,dc=hodon,dc=internal";
  # balcony with a disabled person beside an enabled one.
  locked = balconyWith {
    hodon.users = {
      ada.fullName = "Ada Lovelace";
      charles = {
        fullName = "Charles Babbage";
        enable = false;
      };
    };
    hodon.groups.family.members = [
      "ada"
      "charles"
    ];
  };
  lockedBase = locked.services.nix-hapi-ldap.servers.ldap.entries.${suffix};
  lockedUsers = lockedBase.entries."ou=users".entries;
  # balcony with a service account the facts declare.
  withAccount = balconyWith {
    hodon.serviceAccounts.backup = {
      description = "The backup account.";
      consumers = [ "balcony" ];
    };
  };
  accountUsers =
    withAccount.services.nix-hapi-ldap.servers.ldap.entries.${suffix}.entries."ou=users".entries;
  server = balcony.services.nix-hapi-ldap.servers.ldap;
  base = server.entries.${suffix};
  users = base.entries."ou=users".entries;
  groups = base.entries."ou=groups".entries;
  # The flattened form the reconciler is handed, keyed by DN.
  wire = balcony.services.nix-hapi.trees.ldap.desiredState.ldap.entries;
  slapd = balcony.services.openldap.settings.children;
  mdb = slapd."olcDatabase={1}mdb".attrs;
  frontend = slapd."olcDatabase={-1}frontend".attrs;
  # The module alone, as a hodon with its own PKI runs it.  It sees no facts.
  bare =
    (nixpkgs.lib.nixosSystem {
      specialArgs = hodix.lib.specialArgs;
      modules = [
        hodix.nixosModules.default
        ../system-facts/host.nix
        ../system-facts/secrets.nix
        (home.forHost "balcony")
        { system.stateVersion = "26.05"; }
        {
          hodix.secrets = settings.hodix.secrets;
          hodix.ldap.server = {
            enable = true;
            baseDn = "dc=example,dc=org";
            fqdn = "ldap.example.org";
            tls = {
              caCertificateFile = ./fixtures/with-root/generated/root-ca.crt;
              # The option wants a path and nothing reads the content.
              certificateFile = builtins.toFile "tls-ldap.crt" ''
                -----BEGIN CERTIFICATE-----
                ldap
                -----END CERTIFICATE-----
              '';
              keyFile = "/run/agenix/tls-ldap.example.org.key";
            };
            accounts = {
              backup-service = {
                fullName = "backup-service";
                mail = [ "backup@example.org" ];
              };
              monitor-service.fullName = "monitor-service";
            };
          };
        }
      ];
    }).config;
  bareUsers =
    bare.services.nix-hapi-ldap.servers.ldap.entries."dc=example,dc=org".entries."ou=users".entries;
in
{
  testTheProfileTurnsTheServerOn = {
    expr = balcony.services.openldap.enable;
    expected = true;
  };
  testTheSuffixComesFromTheDomain = {
    expr = mdb.olcSuffix;
    expected = suffix;
  };
  testTheAdminSitsUnderTheSuffix = {
    expr = mdb.olcRootDN;
    expected = "cn=admin,${suffix}";
  };
  testTheRootDseIsReadableByEveryone = {
    expr = lib.head frontend.olcAccess;
    expected = ''{0}to dn.base="" by * read'';
  };
  testTheReconcilerBindsAsTheAdmin = {
    expr = server.provider.bindDn.value;
    expected = "cn=admin,${suffix}";
  };
  testTheSuffixAndItsUnitsAreDeclared = {
    expr = {
      suffix = base.objectClass;
      units = lib.attrNames base.entries;
    };
    expected = {
      suffix = [
        "domain"
        "top"
      ];
      units = [
        "ou=groups"
        "ou=users"
      ];
    };
  };
  testPersonsBecomeEntries = {
    expr = {
      sn = users."uid=ada".sn.value;
      cn = users."uid=ada".cn.value;
    };
    expected = {
      sn = "ada";
      cn = "Ada Lovelace";
    };
  };
  testAPersonKeepsTheirOwnPassword = {
    expr = users."uid=ada".userPassword.__nixhapi;
    expected = "initial-from-path";
  };
  testAServiceAccountsPasswordIsManaged = {
    expr = users."uid=nextcloud-service".userPassword.__nixhapi;
    expected = "managed-from-path";
  };
  testAPersonsMailIsTheirUidAtTheDomain = {
    expr = wire."uid=ada,ou=users,${suffix}".mail.value;
    expected = "ada@home.hodon.internal";
  };
  testSeveralAddressesStayAList = {
    expr =
      (nixos {
        hodix.ldap.server.accounts.ada.mail = [
          "ada@home.hodon.internal"
          "ada@example.org"
        ];
      })
      .services.nix-hapi.trees.ldap.desiredState.ldap.entries."uid=ada,ou=users,${
        suffix
      }".mail.value;
    expected = [
      "ada@example.org"
      "ada@home.hodon.internal"
    ];
  };
  testGroupMembersAreDns = {
    expr = groups."cn=nextcloud-users".member.value;
    expected = [ "uid=ada,ou=users,${suffix}" ];
  };
  testAGroupDescriptionIsCarried = {
    expr = groups."cn=nextcloud-users".description.value;
    expected = "People who can use Nextcloud.";
  };
  testAnEmptyGroupHasNoEntry = {
    expr = groups ? "cn=nobody-yet";
    expected = false;
  };
  testADisabledPersonKeepsAnEntry = {
    expr = lockedUsers ? "uid=charles";
    expected = true;
  };
  testADisabledPersonIsLocked = {
    expr = lockedUsers."uid=charles".userPassword;
    expected = {
      __nixhapi = "managed";
      value = "{CRYPT}!";
    };
  };
  testADisabledPersonIsInNoGroup = {
    expr = lockedBase.entries."ou=groups".entries."cn=family".member.value;
    expected = [ "uid=ada,ou=users,${suffix}" ];
  };
  testADisabledPersonHasNoPasswordSecrets = {
    expr = lib.any (lib.hasPrefix "charles-") (
      lib.attrNames locked.age.secrets
    );
    expected = false;
  };
  testADisabledPersonIsNotLoaded = {
    expr = lib.any (lib.hasPrefix "charles-") (
      locked.systemd.services.nix-hapi-ldap.serviceConfig.LoadCredential
    );
    expected = false;
  };
  testAServiceAccountFromTheFactsIsManaged = {
    expr = accountUsers."uid=backup".userPassword.__nixhapi;
    expected = "managed-from-path";
  };
  testAServiceAccountFromTheFactsHasNoMail = {
    expr = accountUsers."uid=backup" ? mail;
    expected = false;
  };
  testAServiceAccountFromTheFactsCarriesItsDescription = {
    expr = accountUsers."uid=backup".description.value;
    expected = "The backup account.";
  };
  # The module and the facts both declare it, and the two agree.
  testAServiceAccountsPasswordIsHeldByTheLdapHost = {
    expr = {
      inherit (withAccount.age.secrets."backup-ldap-password") shared mode;
      script = withAccount.age.secrets."backup-ldap-password".generator.script;
    };
    expected = {
      shared = true;
      mode = "0440";
      script = "long-passphrase";
    };
  };
  testEveryAccountHasAPasswordHash = {
    expr =
      lib.all (name: balcony.age.secrets ? "${name}-ldap-password-hashed")
        [
          "ada"
          "barbara"
          "nextcloud-service"
        ];
    expected = true;
  };
  testTheServiceGroupReadsItsOwnSecrets = {
    expr = balcony.age.secrets."nextcloud-service-ldap-password".group;
    expected = "nextcloud";
  };
  testEveryHashReachesTheReconciler = {
    expr = lib.all (
      name:
      lib.any (lib.hasPrefix
        "${name}-ldap-password-hashed:"
      ) balcony.systemd.services.nix-hapi-ldap.serviceConfig.LoadCredential
    ) (lib.attrNames balcony.hodix.ldap.server.accounts);
    expected = true;
  };
  testTheServerCertificateIsDeclared = {
    expr = balcony.hodix.tls.certificates ? "ldap.home.hodon.internal";
    expected = true;
  };
  testTheKeyArrivesAsACredential = {
    expr = balcony.systemd.services.openldap.serviceConfig.LoadCredential;
    expected = [
      "tls-ldap-key:/run/agenix/tls-ldap.home.hodon.internal.key"
    ];
  };
  testTheReadyTargetFollowsTheServer = {
    expr = balcony.systemd.services.openldap.before;
    expected = [ "ldap-ready.target" ];
  };
  testThePortIsOpen = {
    expr = lib.elem 636 balcony.networking.firewall.allowedTCPPorts;
    expected = true;
  };
  testPasswordWritersEnterTheAcl = {
    expr = lib.any (lib.hasInfix ''by dn.exact="uid=authelia,ou=users'') (
      (nixos {
        hodix.ldap.server.passwordWriteDns = [
          "uid=authelia,ou=users,${suffix}"
        ];
      })
      .services.openldap.settings.children."olcDatabase={1}mdb".attrs.olcAccess
    );
    expected = true;
  };
  testAnotherHostRunsNoDirectory = {
    expr =
      (balconyWith {
        hodon.hosts.shed = {
          system = "x86_64-linux";
          interfaces.main.ipv4.address = "10.10.0.10";
        };
        hodon.services.ldap.hostName = "shed";
      }).services.openldap.enable;
    expected = false;
  };
  # A client reads where the server is from the option the server reads.
  testAnotherHostKnowsWhereTheServerIs = {
    expr =
      let
        client = balconyWith {
          hodon.hosts.shed = {
            system = "x86_64-linux";
            interfaces.main.ipv4.address = "10.10.0.10";
          };
          hodon.services.ldap.hostName = "shed";
        };
      in
      {
        inherit (client.hodix.ldap.server) baseDn fqdn;
        certificates = lib.attrNames client.hodix.tls.certificates;
      };
    expected = {
      baseDn = suffix;
      fqdn = "ldap.home.hodon.internal";
      certificates = [ ];
    };
  };
  testAnLdapServerKeptByHandRunsNowhere = {
    expr =
      (balconyWith {
        hodon.services.ldap = {
          enable = false;
          hostName = "printer";
        };
      }).services.openldap.enable;
    expected = false;
  };
  testTheModuleReadsNoFacts = {
    expr = lib.attrNames bareUsers;
    expected = [
      "uid=backup-service"
      "uid=monitor-service"
    ];
  };
  testAServiceAccountsMailIsCarried = {
    expr = bareUsers."uid=backup-service".mail.value;
    expected = [ "backup@example.org" ];
  };
  testAnAccountWithoutMailHasNone = {
    expr = bareUsers."uid=monitor-service" ? mail;
    expected = false;
  };
  testAnotherPkiSuppliesItsOwnFiles = {
    expr = {
      suffix =
        bare.services.openldap.settings.children."olcDatabase={1}mdb".attrs.olcSuffix;
      key = bare.services.openldap.settings.attrs.olcTLSCertificateKeyFile;
      ca =
        lib.hasSuffix "root-ca.crt"
          bare.services.openldap.settings.attrs.olcTLSCACertificateFile;
    };
    expected = {
      suffix = "dc=example,dc=org";
      key = "/run/credentials/openldap.service/tls-ldap-key";
      ca = true;
    };
  };
  testTheLdapServerDeclaresItsAlias = {
    expr = balcony.hodix.dns.aliases;
    expected = {
      ldap = "balcony";
    };
  };
  # A hodon without the service has no name for it either.
  testAnAbsentLdapServerDeclaresNoAlias = {
    expr = (nixos { hodon.services.ldap.enable = false; }).hodix.dns.aliases;
    expected = { };
  };
  # hodix does everything short of running the directory there.
  testALdapServerOnAnUnmanagedHostRunsNowhere = {
    expr =
      (nixos {
        hodon.hosts.clickops-ldap.managed = false;
        hodon.services.ldap.hostName = "clickops-ldap";
      }).hodix.ldap.server.enable;
    expected = false;
  };
  testALdapServerOnAnUnmanagedHostKeepsItsAlias = {
    expr =
      (nixos {
        hodon.hosts.clickops-ldap.managed = false;
        hodon.services.ldap.hostName = "clickops-ldap";
      }).hodix.dns.aliases;
    expected = {
      ldap = "clickops-ldap";
    };
  };
}
