# Who the hodon knows.  A group names its members and the groups that are
# members of it.  `allMembers` flattens both, so a service reads one list and
# never a user's record.  See the Users and groups section of
# docs/codebase.org.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  inherit (import ../lib/options.nix { inherit lib; })
    derived
    notLabel
    notLabels
    ;
  cfg = config.hodon;

  userModule =
    { name, ... }:
    {
      options = {
        name = derived {
          type = types.str;
          description = "The user's name.  It is the attribute name.";
          value = name;
        };
        fullName = mkOption {
          type = types.str;
          example = "Ada Lovelace";
          description = "The user's display name.";
        };
        enable = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Whether the user may sign in.  A disabled user keeps their record
            and their LDAP entry, is in no group, and cannot bind.
          '';
        };
      };
    };

  # An unknown name is reported below and counts for nothing here.
  enabledUser = name: cfg.users.${name}.enable or false;
  enabledGroup = name: cfg.groups.${name}.enable or false;

  # Every member group below the named group, however many steps away.  The
  # walk skips a group it has seen, so a cycle ends here and is reported
  # below instead of hanging the evaluation.
  descendants =
    let
      go =
        seen: name:
        if lib.elem name seen then
          [ ]
        else
          let
            direct = cfg.groups.${name}.groups or [ ];
          in
          direct ++ lib.concatMap (go (seen ++ [ name ])) direct;
    in
    name: lib.unique (go [ ] name);

  # The enabled users of the named group and of every enabled group below it.
  # A disabled group ends the walk, so nothing below it counts either.  The
  # result is sorted, since membership is a set and the LDAP entry should not
  # change when the facts are rearranged.
  allMembersOf =
    let
      go =
        seen: name:
        if lib.elem name seen || !enabledGroup name then
          [ ]
        else
          let
            group = cfg.groups.${name};
          in
          lib.filter enabledUser group.members
          ++ lib.concatMap (go (seen ++ [ name ])) group.groups;
    in
    name: lib.sort lib.lessThan (lib.unique (go [ ] name));

  groupModule =
    { name, ... }:
    {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Whether the group exists.  A disabled group has no LDAP entry and
            adds nothing to the groups it is a member of.
          '';
        };
        members = mkOption {
          type = types.listOf types.str;
          default = [ ];
          apply = lib.unique;
          example = [ "ada" ];
          description = ''
            The users in the group, by name.  Each must exist under
            hodon.users.  `allMembers` adds the members of the member groups.
          '';
        };
        groups = mkOption {
          type = types.listOf types.str;
          default = [ ];
          apply = lib.unique;
          example = [ "nextcloud-admins" ];
          description = ''
            The groups that are members of this group.  Their members are its
            members as well.  Each must exist under hodon.groups.
          '';
        };
        allMembers = derived {
          type = types.listOf types.str;
          description = ''
            Every enabled user in the group, by name, including those who
            arrive through a member group.  Sorted.  Membership is declared
            through `members` and `groups`, so this cannot be set.
          '';
          value = allMembersOf name;
        };
      };
    };

  namesUsers =
    path: members:
    map (
      member:
      "${path}.members names `${member}`, and hodon.users has no such user."
    ) (lib.filter (member: !(cfg.users ? ${member})) members);
  namesGroups =
    path: groups:
    map (
      group:
      "${path}.groups names `${group}`, and hodon.groups has no such group."
    ) (lib.filter (group: !(cfg.groups ? ${group})) groups);
  cyclic = lib.filter (name: lib.elem name (descendants name)) (
    lib.attrNames cfg.groups
  );

  failures = lib.concatLists [
    (map (name: "hodon.users.${name}: ${notLabel name}") (
      notLabels (lib.attrNames cfg.users)
    ))
    (map (name: "hodon.groups.${name}: ${notLabel name}") (
      notLabels (lib.attrNames cfg.groups)
    ))
    (lib.concatLists (
      lib.mapAttrsToList (
        name: group: namesUsers "hodon.groups.${name}" group.members
      ) cfg.groups
    ))
    (lib.concatLists (
      lib.mapAttrsToList (
        name: group: namesGroups "hodon.groups.${name}" group.groups
      ) cfg.groups
    ))
    (map (name: "hodon.groups.${name}.groups leads back to `${name}`.") cyclic)
  ];
in
{
  imports = [ ./facts.nix ];

  options.hodon = {
    users = mkOption {
      type = types.attrsOf (types.submodule userModule);
      default = { };
      example = {
        ada.fullName = "Ada Lovelace";
      };
      description = ''
        The hodon's users, by name.  Names are lower-case DNS labels.
      '';
    };
    groups = mkOption {
      type = types.attrsOf (types.submodule groupModule);
      default = { };
      example = {
        family.members = [ "ada" ];
        nextcloud-admins.members = [ "ada" ];
        nextcloud-users.groups = [ "nextcloud-admins" ];
      };
      description = ''
        The hodon's groups.  Each maps one to one onto an LDAP group whose
        members are its `allMembers`, so groups may nest even when LDAP
        cannot.  Names are lower-case DNS labels.
      '';
    };
  };

  config.hodix.facts.failures = failures;
}
