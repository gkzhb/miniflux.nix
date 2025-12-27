{
  config,
  lib,
  pkgs,
}:

# Database preparation:
#
# $ sudo -u postgres -i
#
# $ createuser -P miniflux
# Enter password for new role: ******
# Enter it again: ******
#
# $ createdb -O miniflux miniflux
#
# $ psql miniflux -c 'create extension hstore'
#
# Or alternatively by using SQL:
#
# CREATE ROLE miniflux WITH LOGIN ENCRYPTED PASSWORD 'password';
# CREATE DATABASE miniflux OWNER miniflux;
# \connect miniflux
# CREATE EXTENSION hstore;

let
  cfg = config.services.minifluxng;

  database-url = "host=${cfg.dbHost} user=${cfg.dbUser} dbname=${cfg.dbName} sslmode=${cfg.dbSslMode}";

  # Arg 1: file with database password.
  miniflux-migrate = pkgs.writeShellScriptBin "miniflux-migrate" ''
    export PGPASSWORD=$(< "$1")
    for i in {1..5}; do
      if ${cfg.package}/bin/miniflux -migrate; then
        exit 0
      fi
      if [ $i -lt 5 ]; then
        echo >&2 "Database connection failed, retrying..."
        sleep 1
      fi
    done
    echo >&2 "Failed to migrate database"
    exit 1
  '';

  # Arg 1: file with database password.
  # Arg 2: file with OpenID Connect client secret (optional).
  # Arg 3: file with TLS certificate (optional).
  # Arg 4: file with TLS key (optional, but required if arg 3 is given).
  miniflux = pkgs.writeShellScriptBin "miniflux" ''
    export PGPASSWORD=$(< "$1")
    if [[ $# -gt 1 ]]; then
      export OAUTH2_CLIENT_SECRET=$(< "$2")
    fi
    if [[ $# -gt 2 ]]; then
      export CERT_FILE="$3"
      export KEY_FILE="$4"
    fi
    ${cfg.package}/bin/miniflux
  '';

  # Arg 1: file with database password.
  miniflux-reset-feed-errors = pkgs.writeShellScriptBin "miniflux-reset-feed-errors" ''
    export PGPASSWORD=$(< "$1")
    ${cfg.package}/bin/miniflux -reset-feed-errors
  '';

  # Hardening.
  hardening_config = {
    CapabilityBoundingSet = null;
    LockPersonality = true;
    MemoryDenyWriteExecute = true;
    NoNewPrivileges = true;
    PrivateDevices = true;
    PrivateUsers = true;
    ProcSubset = "pid";
    ProtectClock = true;
    ProtectControlGroups = true;
    ProtectHome = true;
    ProtectHostname = true;
    ProtectKernelLogs = true;
    ProtectKernelModules = true;
    ProtectKernelTunables = true;
    ProtectProc = "invisible";
    ProtectSystem = "strict";
    RemoveIPC = true;
    RestrictAddressFamilies = "AF_INET AF_INET6";
    RestrictNamespaces = true;
    RestrictRealtime = true;
    SystemCallArchitectures = "native";
    SystemCallFilter = [
      "@system-service"
      "~@privileged"
    ];
    UMask = "0077";
  };
in
{

  options.services.minifluxng = with lib; {
    enable = mkEnableOption "Miniflux NG";

    enableDebugMode = mkEnableOption "Enable debug mode, which increases log level";

    package = mkOption {
      type = types.package;
      default = pkgs.miniflux;
      example = literalExpression "pkgs.miniflux";
      description = ''
        Miniflux package to use.
      '';
    };

    logLevel = mkOption {
      type = types.enum [
        "debug"
        "info"
        "warning"
        "error"
      ];
      default = "info";
      description = ''
        Logging level.
      '';
    };

    dbHost = mkOption {
      type = types.str;
      default = "localhost";
      description = "The PostgreSQL hostname or IP.";
    };

    dbUser = mkOption {
      type = types.str;
      default = "miniflux";
      description = "PostgreSQL Database user.";
    };

    dbName = mkOption {
      type = types.str;
      default = "miniflux";
      description = "PostgreSQL Database name.";
    };

    dbSslMode = mkOption {
      type = types.enum [
        "disable"
        "allow"
        "prefer"
        "require"
      ];
      default = "disable";
      description = "PostgreSQL SSL mode.";
    };

    enableOidc = mkEnableOption "Enable OpenID Connect";

    oidcClientId = mkOption {
      type = types.str;
      description = ''
        OpenID Connect client ID. A Client secret is required
        for OpenID Connect.
      '';
    };

    oidcRedirectUrl = mkOption {
      type = types.str;
      description = "OpenID Connect redirect URL.";
      example = ''
        https://my.domain.tld/oauth2/oidc/callback
      '';
    };

    oidcDiscoveryEndpoint = mkOption {
      type = types.str;
      description = ''
        OpenID Connect discovery URL. Note that Miniflux
        appends .well-known/openid-configuration to this URI,
        so be sure to omit that. Please further note that
        this URI needs to be the same as the discovery URI
        returns as issuer.
      '';
      example = ''
        https://id.domain.tld/dex
      '';
    };

    enableOidcUserCreation = mkEnableOption ''
      Automatically create a user for successfully authenticated
      OpenID Connect users.
    '';

    listenAddress = mkOption {
      type = types.str;
      default = "127.0.0.1:8088";
      description = ''
        Miniflux listen address, which is a Go like listen address
        consisting of the IP address followed by ':' and the port.
      '';
      example = "::1:8088";
    };

    tlsCertificateFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "Path to TLS certificate.";
    };

    tlsKeyFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "Path to TLS key.";
    };

    baseUrl = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Base URL to generate HTML links and base path for cookies.";
    };

    enableMetrics = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Enable metrics collection. It exposes a /metrics end-point.
      '';
    };

    metricsAllowedNetworks = mkOption {
      type = types.str;
      default = "127.0.0.1/8";
      description = ''
        List of networks allowed to access the /metrics endpoint
        (comma-separated values). Default: 127.0.0.1/8.
      '';
    };
  };

  ### Implementation

  config = lib.mkIf cfg.enable {

    sops.secrets."miniflux/pg-password" = { };
    sops.secrets."miniflux/oidc-client-secret" = lib.mkIf (cfg.enableOidc) { };

    systemd.services.minifluxng-migrate = {
      description = "Miniflux migrate database";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ] ++ lib.optional (cfg.dbHost == "localhost") "postgresql.service";
      wants = lib.optional (cfg.dbHost == "localhost") "postgresql.service";

      environment.DATABASE_URL = database-url;

      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        RuntimeDirectory = "miniflux"; # Creates /run/miniflux.
        LoadCredential = "pg-password:/run/secrets/miniflux/pg-password";
        ExecStart = ''
          ${miniflux-migrate}/bin/miniflux-migrate \
                    ''${CREDENTIALS_DIRECTORY}/pg-password
        '';
      }
      // hardening_config;
    };

    systemd.services.minifluxng = {
      description = "Miniflux";
      wantedBy = [ "multi-user.target" ];
      requires = [ "minifluxng-migrate.service" ];
      after = [
        "network.target"
        "minifluxng-migrate.service"
      ];

      environment = {
        DATABASE_URL = database-url;
        LOG_LEVEL = cfg.logLevel;
        LISTEN_ADDR = cfg.listenAddress;
        METRICS_COLLECTOR = if cfg.enableMetrics then "1" else "0";
        METRICS_ALLOWED_NETWORKS = cfg.metricsAllowedNetworks;
        OAUTH2_CLIENT_ID = lib.optionalString cfg.enableOidc cfg.oidcClientId;
        OAUTH2_PROVIDER = lib.optionalString cfg.enableOidc "oidc";
        OAUTH2_OIDC_DISCOVERY_ENDPOINT = lib.optionalString cfg.enableOidc cfg.oidcDiscoveryEndpoint;
        OAUTH2_REDIRECT_URL = lib.optionalString cfg.enableOidc cfg.oidcRedirectUrl;
        OAUTH2_USER_CREATION = if cfg.enableOidcUserCreation then "1" else "0";
      }
      // lib.optionalAttrs (cfg.baseUrl != null) { BASE_URL = cfg.baseUrl; };

      serviceConfig = {
        Type = "simple";
        DynamicUser = true;
        RuntimeDirectory = "miniflux"; # Creates /run/miniflux.

        LoadCredential = [
          "pg-password:/run/secrets/miniflux/pg-password"
        ]
        ++ (lib.optional cfg.enableOidc "oidc-client-secret:/run/secrets/miniflux/oidc-client-secret")
        ++ (lib.optional (cfg.tlsCertificateFile != null) "tls-cert:${cfg.tlsCertificateFile}")
        ++ (lib.optional (cfg.tlsKeyFile != null) # nofmt
          "tls-key:${cfg.tlsKeyFile}"
        );

        ExecStart = ''
          ${miniflux}/bin/miniflux \
                    ''${CREDENTIALS_DIRECTORY}/pg-password \
        ''
        + lib.optionalString (cfg.enableOidc) "\${CREDENTIALS_DIRECTORY}/oidc-client-secret "
        + lib.optionalString (cfg.tlsCertificateFile != null) "\${CREDENTIALS_DIRECTORY}/tls-cert "
        + lib.optionalString (cfg.tlsKeyFile != null) "\${CREDENTIALS_DIRECTORY}/tls-key";
      }
      // hardening_config;
    };

    systemd.services.minifluxng-reset-feed-errors = {
      description = "Miniflux reset feed errors";
      wants = [ "minifluxng.service" ];
      after = [
        "network.target"
        "minifluxng.service"
      ];
      environment.DATABASE_URL = database-url;
      startAt = "00/4:00"; # Every four hours.
      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        RuntimeDirectory = "miniflux"; # Creates /run/miniflux.
        LoadCredential = "pg-password:/run/secrets/miniflux/pg-password";
        ExecStart = ''
          ${miniflux-reset-feed-errors}/bin/miniflux-reset-feed-errors \
                    ''${CREDENTIALS_DIRECTORY}/pg-password
        '';
      }
      // hardening_config;
    };
  };
}
