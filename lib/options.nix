# Option types and helpers shared by the agnostic modules.
{ lib }:
let
  inherit (lib) mkOption types;
  ipv4 = import ./ipv4.nix { inherit lib; };
  labelPattern = "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?";
  isLabel = name: builtins.match labelPattern name != null;
  # What NixOS accepts for networking.hostName.  RFC 1123 has no underscore,
  # and a device announces a name with one, so the allowance is NixOS's.
  hostNamePattern = "[[:alnum:]]([[:alnum:]_-]{0,61}[[:alnum:]])?";
  isHostName = name: builtins.match hostNamePattern name != null;
  pemBegin = "-----BEGIN CERTIFICATE-----";
  pemEnd = "-----END CERTIFICATE-----";
in
{
  inherit isLabel;
  # Every hodon's domain is `<name>` under this, and a root certificate signs
  # for all of it by default so a bridge can answer for a federated hodon.
  internalDomain = "hodon.internal";
  dnsLabel = types.strMatching labelPattern;
  notLabel = name: "`${name}` is not a lower-case DNS label.";
  notLabels = names: lib.filter (name: !isLabel name) names;
  hostName = types.strMatching hostNamePattern;
  notHostName =
    name:
    "`${name}` is not a host name.  Letters, digits, hyphens, and underscores,"
    + " starting and ending with a letter or digit.";
  notHostNames = names: lib.filter (name: !isHostName name) names;

  # A named type keeps the octet pattern out of error messages.
  ipv4Address = lib.mkOptionType {
    name = "ipv4Address";
    description = "IPv4 address in dotted-decimal notation";
    descriptionClass = "noun";
    check = value: lib.isString value && ipv4.isAddress value;
    merge = lib.mergeEqualOption;
  };

  # Option documentation is generated without a configured hodon.  The fixed
  # defaultText keeps it from forcing the value.
  derived =
    {
      type,
      description,
      value,
    }:
    mkOption {
      inherit type description;
      readOnly = true;
      default = value;
      defaultText = lib.literalMD "derived";
    };

  # The `hostName` of a service placed by the facts.  Every such service
  # defaults to the same host, so the default lives here and the facts file
  # declares the rest of its options itself.
  serviceHostName =
    config:
    mkOption {
      type = types.str;
      default = config.hodon.defaultHostName;
      defaultText = lib.literalMD "`hodon.defaultHostName`";
      description = "The `hodon.hosts` entry the service is at.";
    };

  # Nix cannot parse X.509, so this checks the framing and nothing more.
  pemCertificate = lib.mkOptionType {
    name = "pemCertificate";
    description = "one PEM encoded X.509 certificate";
    descriptionClass = "noun";
    check =
      value:
      lib.isString value
      && lib.hasPrefix pemBegin (lib.trim value)
      && lib.hasSuffix pemEnd (lib.trim value)
      && lib.length (lib.splitString pemBegin value) == 2;
    merge = lib.mergeEqualOption;
  };
  wireguardKey = lib.mkOptionType {
    name = "wireguardKey";
    description = "WireGuard public key, 32 bytes in base64";
    descriptionClass = "noun";
    check =
      value:
      lib.isString value && builtins.match "[A-Za-z0-9+/]{43}=" value != null;
    merge = lib.mergeEqualOption;
  };
  wireguardEndpoint = lib.mkOptionType {
    name = "wireguardEndpoint";
    description = "host:port, with an IPv6 host in brackets";
    descriptionClass = "noun";
    check =
      value:
      lib.isString value
      &&
        builtins.match "(\\[[0-9a-fA-F:.]+]|[A-Za-z0-9.-]+):[0-9]{1,5}" value
        != null;
    merge = lib.mergeEqualOption;
  };
  # An ed25519 key is always 68 base64 characters, so the pattern is exact.  A
  # comment and a trailing newline are allowed, since the text usually comes
  # straight from a .pub file.
  sshEd25519PublicKey = lib.mkOptionType {
    name = "sshEd25519PublicKey";
    description = "OpenSSH ed25519 public key, as written in a .pub file";
    descriptionClass = "noun";
    check =
      value:
      lib.isString value
      &&
        builtins.match
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI[A-Za-z0-9+/]{43}( [^\n]*)?\n?"
          value != null;
    merge = lib.mergeEqualOption;
  };
}
