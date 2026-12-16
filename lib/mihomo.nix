{
  # Render the shared mihomo YAML template for sops.templates on macOS and NixOS.
  # nameserver-policy is emitted verbatim because Mihomo matches first-hit and
  # Nix attrsets sort keys alphabetically (putting geosite:cn before domain overrides).
  mkConfig =
    {
      secretPlaceholder,
      providerPath,
      lanAddress ? null,
      lanSocksUdp ? true,
      dnsListen ? null,
      hosts ? { },
      enableTproxy ? false,
      enableSniffer ? false,
      blockedSelfCidrs ? [ ],
    }:
    let
      homeWeb = import ./home-web.nix;
      proxyLib = import ./proxy.nix;
      indent2 = s: "  " + builtins.replaceStrings [ "\n" ] [ "\n  " ] s;

      googleCnDnsPolicy = builtins.concatStringsSep "\n" (
        map (
          d:
          "    '+.${d}':\n"
          + "      - 'https://1.1.1.1/dns-query#EGRESS'\n"
          + "      - 'https://8.8.8.8/dns-query#EGRESS'"
        ) proxyLib.googleCnDomains
      );

      # Match Google's .cn suffixes explicitly rather than GEOSITE,google@cn:
      # xray-rules-dat's google@cn includes China GGC regexes (sn-(2x3|ni5|j5o))
      # whose ISP-local caches drop connections from overseas egress IPs.
      googleCnRules = builtins.concatStringsSep "\n" (
        map (d: "  - DOMAIN-SUFFIX,${d},EGRESS") proxyLib.googleCnDomains
      );

      listeners = builtins.concatStringsSep "\n" (
        map indent2 (
          [
            ''
              - name: http-lo
                type: http
                port: 10809
                listen: 127.0.0.1
              - name: socks-lo
                type: socks
                port: 10808
                listen: 127.0.0.1
                udp: true''
          ]
          ++ (
            if lanAddress == null then
              [ ]
            else
              [
                ''
                  - name: http-lan
                    type: http
                    port: 10809
                    listen: ${lanAddress}
                  - name: socks-lan
                    type: socks
                    port: 10808
                    listen: ${lanAddress}
                    udp: ${if lanSocksUdp then "true" else "false"}''
              ]
          )
          ++ (
            if !enableTproxy then
              [ ]
            else
              [
                ''
                  - name: tproxy-lo
                    type: tproxy
                    port: 12345
                    listen: 127.0.0.1
                    udp: true''
              ]
          )
        )
      );

      hostsBlock =
        if hosts == { } then
          ""
        else
          "\nhosts:\n"
          + builtins.concatStringsSep "\n" (
            map (name: "  ${name}: ${hosts.${name}}") (builtins.attrNames hosts)
          )
          + "\n";

      dnsExtras =
        (if hosts != { } then "  use-hosts: true\n" else "")
        + (if dnsListen == null then "" else "  listen: ${dnsListen}\n  enhanced-mode: redir-host\n");

      # Keep override-destination false so DstIP stays intact for IP rules while
      # sniffed hostnames still match GEOSITE rules.
      snifferBlock =
        if !enableSniffer then
          ""
        else
          ''
            sniffer:
              enable: true
              parse-pure-ip: true
              override-destination: false
              sniff:
                HTTP:
                  ports: [80, 8080-8880]
                TLS:
                  ports: [443, 8443]
                QUIC:
                  ports: [443, 8443]

          '';

      selfRule =
        if blockedSelfCidrs == [ ] then
          ""
        else
          let
            inbounds =
              if lanAddress == null then
                "(OR,((IN-NAME,http-lo),(IN-NAME,socks-lo)))"
              else
                "(OR,((IN-NAME,http-lo),(IN-NAME,socks-lo),(IN-NAME,http-lan),(IN-NAME,socks-lan)))";
            cidrs = [
              "127.0.0.0/8"
              "::1/128"
              "0.0.0.0/8"
            ]
            ++ blockedSelfCidrs;
            cidrTerm =
              c: "(${if builtins.match ".*:.*" c != null then "IP-CIDR6" else "IP-CIDR"},${c},no-resolve)";
            targets = builtins.concatStringsSep "," ([ "(DOMAIN,localhost)" ] ++ map cidrTerm cidrs);
          in
          "  - AND,(${inbounds},(OR,(${targets}))),REJECT";
    in
    ''
      mode: rule
      unified-delay: true
      log-level: warning
      external-controller: 127.0.0.1:9090
      secret: "${secretPlaceholder}"
      geodata-mode: true
      geodata-loader: memconservative
      geo-auto-update: false

      profile:
        store-selected: true

      listeners:
      ${listeners}
      ${hostsBlock}
      dns:
        enable: true
      ${dnsExtras}  default-nameserver:
          - 223.5.5.5
          - 119.29.29.29
        proxy-server-nameserver:
          - https://223.5.5.5/dns-query
          - https://doh.pub/dns-query
        nameserver-policy:
      ${googleCnDnsPolicy}
          '+.midashood.top':
            - https://223.5.5.5/dns-query
          '+.ntp.org':
            - https://223.5.5.5/dns-query
          'geosite:cn':
            - https://223.5.5.5/dns-query
            - https://doh.pub/dns-query
        nameserver:
          - 'https://1.1.1.1/dns-query#EGRESS'
          - 'https://8.8.8.8/dns-query#EGRESS'

      ${snifferBlock}proxy-providers:
        sub:
          type: file
          path: ${providerPath}
          health-check:
            enable: true
            url: https://www.gstatic.com/generate_204
            interval: 300

      proxies:
        - name: XRAY
          type: socks5
          server: 127.0.0.1
          port: 20808
          udp: true

      proxy-groups:
        - name: EGRESS
          type: select
          proxies:
            - XRAY
            - CLASH-AUTO
            - CLASH-NODE
        - name: CLASH-AUTO
          type: url-test
          use:
            - sub
          url: https://www.gstatic.com/generate_204
          interval: 300
          tolerance: 100
          empty-fallback: REJECT
        - name: CLASH-NODE
          type: select
          use:
            - sub
          empty-fallback: REJECT
        - name: CLASH-JP
          type: url-test
          use:
            - sub
          filter: '^日本'
          url: https://www.gstatic.com/generate_204
          interval: 300
          tolerance: 100
          empty-fallback: REJECT

      rules:
      ${selfRule}
        - GEOSITE,dlsite,CLASH-JP
      ${googleCnRules}
        - IP-CIDR,223.5.5.5/32,DIRECT,no-resolve
        - IP-CIDR,114.114.114.114/32,DIRECT,no-resolve
        - IP-CIDR,104.237.155.94/32,DIRECT,no-resolve
        - IP-CIDR,1.1.1.1/32,EGRESS,no-resolve
        - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
        - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve
        - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
        - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve
        - AND,((NETWORK,UDP),(DST-PORT,123)),DIRECT
        - DOMAIN-SUFFIX,${homeWeb.zone},DIRECT
        - GEOIP,private,DIRECT,no-resolve
        - GEOSITE,cn,DIRECT
        - GEOIP,cn,DIRECT
        - MATCH,EGRESS
    '';

  mkProxySwitch =
    {
      pkgs,
      baseConfig,
      secretPath,
      providerPath,
      providerMode ? "0600",
    }:
    let
      script =
        builtins.replaceStrings
          [
            "@baseConfig@"
            "@secretPath@"
            "@providerPath@"
            "@providerMode@"
            "@fzfBin@"
          ]
          [
            baseConfig
            secretPath
            providerPath
            providerMode
            (pkgs.lib.getExe pkgs.fzf)
          ]
          (builtins.readFile ./proxy-switch.py);
    in
    pkgs.writers.writePython3Bin "proxy-switch" {
      libraries = [ pkgs.python3Packages.pyyaml ];
      flakeIgnore = [ "E501" ];
    } script;
}
