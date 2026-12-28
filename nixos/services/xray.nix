{ secretName }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  secret = config.sops.secrets.${secretName};
in
{
  sops.secrets.${secretName} = {
    sopsFile = ../../secrets/xray_upstream.conf;
    format = "binary";
    mode = "0400";
    restartUnits = [ "xray.service" ];
  };

  services.xray = {
    enable = true;
    settingsFile = secret.path;
  };

  # The live secret still belongs to the old generation until activation.
  # Keep plaintext in the pipe and parser diagnostics out of deployment logs.
  system.preSwitchChecks.xray = ''
    echo "Checking candidate Xray configuration..."
    SOPS_AGE_KEY_FILE=${lib.escapeShellArg config.sops.age.keyFile} \
      ${lib.getExe pkgs.sops} decrypt --input-type binary --output-type binary ${secret.sopsFile} \
      | ${config.services.xray.package}/bin/xray run -test -format json -config stdin: >/dev/null 2>&1
  '';
}
