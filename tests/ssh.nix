{
  lib,
  nix-darwin,
  nixpkgs,
  hodix,
}:
let
  home = hodix.lib.mkHodon { modules = [ ./home.nix ]; };
  nixos =
    extra:
    (nixpkgs.lib.nixosSystem {
      specialArgs = hodix.lib.specialArgs;
      modules = [
        hodix.nixosModules.default
        ../system-facts/host.nix
        ../system-facts/ssh.nix
        (home.forHost "balcony")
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
        ../system-facts/ssh.nix
        (home.forHost "patio")
        extra
      ];
    }).config;
  balcony = nixos { };
  patio = darwin { };
  patioKey = home.hodon.hosts.patio.sshHostKey;
in
{
  testEveryHostWithAKeyIsKnown = {
    expr = lib.attrNames balcony.programs.ssh.knownHosts;
    expected = [
      "balcony.home.hodon.internal"
      "patio.home.hodon.internal"
    ];
  };
  testTheKeyIsTheHostsOwn = {
    expr =
      balcony.programs.ssh.knownHosts."patio.home.hodon.internal".publicKey;
    expected = patioKey;
  };
  testTheNameTheShortNameAndEveryAddressMatch = {
    expr =
      balcony.programs.ssh.knownHosts."balcony.home.hodon.internal".hostNames;
    expected = [
      "balcony.home.hodon.internal"
      "balcony"
      "10.10.0.9"
      "192.168.102.9"
    ];
  };
  testAnAliasOfTheHostMatchesToo = {
    expr =
      (nixos { hodix.dns.aliases.nas = "patio"; })
      .programs.ssh.knownHosts."patio.home.hodon.internal".hostNames;
    expected = [
      "patio.home.hodon.internal"
      "patio"
      "nas.home.hodon.internal"
      "10.10.0.20"
    ];
  };
  testAHostWithoutAKeyIsLeftOut = {
    expr =
      (nixos { hodon.hosts.patio.sshHostKey = lib.mkForce null; })
      .programs.ssh.knownHosts
        ? "patio.home.hodon.internal";
    expected = false;
  };
  testTheFileCarriesTheLine = {
    expr = lib.hasInfix "patio.home.hodon.internal,patio,10.10.0.20 ${
      patioKey
    }" balcony.environment.etc."ssh/ssh_known_hosts".text;
    expected = true;
  };
  testDarwinKnowsTheSameHosts = {
    expr =
      patio.programs.ssh.knownHosts."balcony.home.hodon.internal".publicKey;
    expected = home.hodon.hosts.balcony.sshHostKey;
  };
  testDarwinWritesTheFile = {
    expr =
      lib.hasInfix
        "balcony.home.hodon.internal,balcony,10.10.0.9,192.168.102.9 "
        patio.environment.etc."ssh/ssh_known_hosts".text;
    expected = true;
  };
  testAnEntryIsOverridable = {
    expr =
      (nixos {
        programs.ssh.knownHosts."patio.home.hodon.internal".hostNames = [
          "patio"
        ];
      }).programs.ssh.knownHosts."patio.home.hodon.internal".hostNames;
    expected = [ "patio" ];
  };
}
