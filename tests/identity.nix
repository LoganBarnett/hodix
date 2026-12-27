{ lib, hodix }:
let
  inherit (hodix.lib) mkHodon;

  home = {
    imports = [ ./home.nix ];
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
        nextcloud-users = {
          members = [ "barbara" ];
          groups = [ "nextcloud-admins" ];
        };
        empty = { };
      };
    };
  };
  cycle.hodon.groups = {
    a.groups = [ "b" ];
    b.groups = [ "a" ];
  };

  hodonOf =
    extra:
    (mkHodon {
      modules = [
        home
        extra
      ];
    }).hodon;
  configOf =
    extra:
    (lib.evalModules {
      modules = [
        ../agnostic-modules/identity.nix
        home
        extra
      ];
    }).config;
  failuresOf = extra: (configOf extra).hodix.facts.failures;
  fails = needle: extra: lib.any (lib.hasInfix needle) (failuresOf extra);
  rejects = value: !(builtins.tryEval (builtins.deepSeq value value)).success;

  hodon = hodonOf { };
in
{
  testAllMembersFollowMembers = {
    expr = hodon.groups.family.allMembers;
    expected = [
      "ada"
      "barbara"
    ];
  };
  testAllMembersFollowMemberGroups = {
    expr = hodon.groups.nextcloud-users.allMembers;
    expected = [
      "ada"
      "barbara"
    ];
  };
  testNestingIsOneWay = {
    expr = hodon.groups.nextcloud-admins.allMembers;
    expected = [ "ada" ];
  };
  testAllMembersFollowMemberGroupsAnyDepth = {
    expr =
      (hodonOf {
        hodon.users.charles.fullName = "Charles Babbage";
        hodon.groups.staff.members = [ "charles" ];
        hodon.groups.nextcloud-admins.groups = [ "staff" ];
      }).groups.nextcloud-users.allMembers;
    expected = [
      "ada"
      "barbara"
      "charles"
    ];
  };
  testEmptyGroupHasNoMembers = {
    expr = hodon.groups.empty.allMembers;
    expected = [ ];
  };
  testAllMembersAreSorted = {
    expr =
      (hodonOf {
        hodon.groups.family.members = lib.mkForce [
          "barbara"
          "ada"
        ];
      }).groups.family.allMembers;
    expected = [
      "ada"
      "barbara"
    ];
  };
  testMembersAreListedOnce = {
    expr =
      (hodonOf { hodon.groups.family.members = [ "ada" ]; })
      .groups.family.members;
    expected = [
      "ada"
      "barbara"
    ];
  };
  testADisabledUserIsInNoGroup = {
    expr =
      let
        groups = (hodonOf { hodon.users.barbara.enable = false; }).groups;
      in
      [
        groups.family.allMembers
        groups.nextcloud-users.allMembers
      ];
    expected = [
      [ "ada" ]
      [ "ada" ]
    ];
  };
  testADisabledUserStaysAUser = {
    expr = (hodonOf { hodon.users.barbara.enable = false; }).users ? barbara;
    expected = true;
  };
  testADisabledGroupAddsNothing = {
    expr =
      (hodonOf { hodon.groups.nextcloud-admins.enable = false; })
      .groups.nextcloud-users.allMembers;
    expected = [ "barbara" ];
  };
  # A disabled group ends the walk, so a group below it is unreachable too.
  testADisabledGroupHidesWhatIsBelowIt = {
    expr =
      (hodonOf {
        hodon.users.charles.fullName = "Charles Babbage";
        hodon.groups.staff.members = [ "charles" ];
        hodon.groups.nextcloud-admins = {
          enable = false;
          groups = [ "staff" ];
        };
      }).groups.nextcloud-users.allMembers;
    expected = [ "barbara" ];
  };
  testUserName = {
    expr = hodon.users.ada.name;
    expected = "ada";
  };
  testNoUsersIsValid = {
    expr = (mkHodon { modules = [ ./home.nix ]; }).hodon.groups;
    expected = { };
  };
  testGoodIdentityHasNoFailures = {
    expr = failuresOf { };
    expected = [ ];
  };
  testFactsStayPureData = {
    expr = builtins.fromJSON (builtins.toJSON hodon) == hodon;
    expected = true;
  };

  testUnknownUserFails = {
    expr = fails "hodon.users has no such user" {
      hodon.groups.family.members = [ "charles" ];
    };
    expected = true;
  };
  testUnknownUserNamesTheGroup = {
    expr = fails "hodon.groups.family.members names `charles`" {
      hodon.groups.family.members = [ "charles" ];
    };
    expected = true;
  };
  testUnknownGroupFails = {
    expr = fails "hodon.groups has no such group" {
      hodon.groups.family.groups = [ "famly" ];
    };
    expected = true;
  };
  testUnknownGroupNamesTheGroup = {
    expr = fails "hodon.groups.family.groups names `famly`" {
      hodon.groups.family.groups = [ "famly" ];
    };
    expected = true;
  };
  testCycleFails = {
    expr = fails "hodon.groups.a.groups leads back to `a`" cycle;
    expected = true;
  };
  testSelfMembershipFails = {
    expr = fails "leads back to `family`" {
      hodon.groups.family.groups = [ "family" ];
    };
    expected = true;
  };
  testCycleStillHasMembers = {
    expr = (configOf cycle).hodon.groups.a.allMembers;
    expected = [ ];
  };
  testUserNameMustBeALabel = {
    expr = fails "hodon.users.Ada" { hodon.users.Ada.fullName = "Ada"; };
    expected = true;
  };
  testGroupNameMustBeALabel = {
    expr = fails "hodon.groups.Family" { hodon.groups.Family = { }; };
    expected = true;
  };
  testAllMembersCannotBeSet = {
    expr = rejects (hodonOf {
      hodon.groups.family.allMembers = [ "ada" ];
    });
    expected = true;
  };
  testAUserNamesNoGroups = {
    expr = rejects (hodonOf {
      hodon.users.ada.groups = [ "family" ];
    });
    expected = true;
  };
  testFullNameIsRequired = {
    expr = rejects (hodonOf {
      hodon.users.charles = { };
    });
    expected = true;
  };
}
