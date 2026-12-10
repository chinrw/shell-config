{
  config,
  lib,
  isServer,
  isPublic,
  hostname,
  ...
}:
{
  sops = lib.mkIf (hostname != "aliyun") {
    age.keyFile = "${config.xdg.configHome}/sops/age/keys.txt"; # must have no password!
    # It's also possible to use a ssh key, but only when it has no password:
    #age.sshKeyPaths = [ "/home/user/path-to-ssh-key" ];
    defaultSopsFile =
      if (!isPublic) then ../../secrets/common.yaml else ../../secrets/public/hosts.yaml;
    defaultSopsFormat = "yaml";
    secrets = {
      "proxy/work" = {
        # sopsFile = ./secrets.yml.enc; # optionally define per-secret files

        # %r gets replaced with a runtime directory, use %% to specify a '%'
        # sign. Runtime dir is $XDG_RUNTIME_DIR on linux and $(getconf
        # DARWIN_USER_TEMP_DIR) on darwin.
        # path = "%r/test.txt";
      };
      "atuin_key" = { };
      "git_allowed_signers" = { };
      "proxy/clash" = { };
    }
    // lib.optionalAttrs (!isServer) {
      "proxy/clash_mini" = { };
    }
    // lib.optionalAttrs (hostname == "nixos-lxc") {
      "commandcode-api-key" = {
        sopsFile = ../../secrets/commandcode.yaml;
        key = "api_key";
      };
    };
  };
}
