# Turns the hodon's secrets settings and the host's own facts into agenix-rekey
# configuration.  Each value is a default so a host can still override it.
{ config, lib, ... }:
let
  cfg = config.hodix.secrets;
  host = config.hodix.host;
  # An intermediary secret is never encrypted to the host, so a host that holds
  # nothing else needs no key.
  holdsSecrets = lib.any (secret: !secret.intermediary) (
    lib.attrValues config.age.secrets
  );
in
{
  config = {
    assertions = [
      {
        assertion = cfg.directory != null;
        message =
          "hodix.secrets.directory is null, so the secrets module has nowhere to put anything.";
      }
      {
        assertion = !holdsSecrets || host.sshHostKey != null;
        message = "hodon.hosts.${
          host.name
        }.sshHostKey is null, so no secret can be encrypted for the host.";
      }
    ];
    age.secrets = lib.mkMerge [
      {
        # The host's SSH key.  We can set this because the installer sets it
        # up before first boot.  It doesn't need to be in the `/run/agenix`
        # directory, so we do the kludgey thing and set it as intermediary,
        # even though it is intermediary to nothing..
        "${host.name}-ssh-host-key" = {
          generator.script = "ssh-ed25519-with-pub";
          intermediary = true;
        };
      }
      # The secrets the facts say this host holds.  A systemd unit reads them
      # through LoadCredential as root, so no owner or mode is set here.  The
      # generator is a default so a module that knows the secret better can
      # say so.
      (lib.mapAttrs
        (
          _: secret:
          {
            shared = true;
          }
          // lib.optionalAttrs (secret.generator != null) {
            generator.script = lib.mkDefault secret.generator;
          }
        )
        (
          lib.filterAttrs (
            _: secret: lib.elem host.name secret.consumers
          ) config.hodon.secrets
        )
      )
    ];
    age.rekey = lib.mkIf (cfg.directory != null) {
      storageMode = lib.mkDefault "local";
      secretsDir = lib.mkDefault (cfg.directory + "/issued");
      generatedSecretsDir = lib.mkDefault (cfg.directory + "/generated");
      localStorageDir = lib.mkDefault (cfg.directory + "/rekeyed/${host.name}");
      masterIdentities = lib.mkDefault cfg.masterIdentities;
      hostPubkey = lib.mkIf (host.sshHostKey != null) (
        lib.mkDefault (lib.trim host.sshHostKey)
      );
    };
  };
}
