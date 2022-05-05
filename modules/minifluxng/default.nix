{ config, lib, pkgs }:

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

with lib;

let
  cfg = config.services.minifluxng;

  database-url = "host=${cfg.dbhost} user=${cfg.dbuser} dbname=${cfg.dbname} sslmode=${cfg.ssl-mode}";

  # Arg 1: file with database password.
  miniflux-migrate = pkgs.writeShellScriptBin "miniflux-migrate" ''
    export PGPASSWORD=$(< "$1")
    ${pkgs.miniflux}/bin/miniflux -migrate
  '';

  # Arg 1: file with database password.
  # Arg 2: file with admin username.
  # Arg 3: file with admin password.
  miniflux-create-admin = pkgs.writeShellScriptBin "miniflux-create-admin" ''
    export PGPASSWORD=$(< "$1")
    export ADMIN_USERNAME=$(< "$2")
    export ADMIN_PASSWORD=$(< "$3")
    ${pkgs.miniflux}/bin/miniflux -create-admin
  '';

  # Arg 1: file with database password.
  # Arg 2: file with admin username.
  # Arg 3: file with admin password.
  miniflux = pkgs.writeShellScriptBin "miniflux" ''
    export PGPASSWORD=$(< "$1")
    ${pkgs.miniflux}/bin/miniflux
  '';

  # Arg 1: file with database password.
  # Arg 2: file with admin username.
  # Arg 3: file with admin password.
  miniflux-reset-feed-errors = pkgs.writeShellScriptBin "miniflux-reset-feed-errors" ''
    export PGPASSWORD=$(< "$1")
    ${pkgs.miniflux}/bin/miniflux -reset-feed-errors
  '';

  # Hardening.
  hardening = {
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
    SystemCallFilter = [ "@system-service" "~@privileged" "~@resources" ];
    UMask = 0077;
  };

in {

  options.services.minifluxng = {
    enable = mkEnableOption "Miniflux NG";

    dbhost = mkOption {
      type = types.str;
      default = "localhost";
      description = ''
        The PostgreSQL host.
      '';
    };

    dbuser = mkOption {
      type = types.str;
      default = "miniflux";
      description = ''
        PostgreSQL Database user.
      '';
    };

    dbname = mkOption {
      type = types.str;
      default = "miniflux";
      description = ''
        PostgreSQL Database name.
      '';
    };

    ssl-mode = mkOption {
      type = types.enum [ "disable" "allow" "prefer" "require" ];
      default = "disable";
      description = ''
        PostgreSQL SSL mode.
      '';
    };

    listen-address = mkOption {
      type = types.str;
      default = "127.0.0.1:8088";
      description = ''
        Miniflux listen address, which is a Go like listen address
        consisting of the IP address followed by ':' and the port.
      '';
      example = "::1:8088";
    };

    metrics-enable = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Enable metrics collection. It exposes a /metrics end-point.
      '';
    };

    metrics-allowed-networks = mkOption {      type = types.str;
      default = "127.0.0.1/8";
      description = ''
        List of networks allowed to access the /metrics endpoint
        (comma-separated values). Default: 127.0.0.1/8.
      '';
    };
  };

  ### Implementation

  config = mkIf cfg.enable {

    sops.secrets."miniflux/pg-password" = {};
    sops.secrets."miniflux/admin-username" = {};
    sops.secrets."miniflux/admin-password" = {};

    systemd.services.minifluxng-migrate = {
      description = "Miniflux migrate database";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      environment.DATABASE_URL = database-url;

      # TODO max runtime, if over then kill

      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        RuntimeDirectory = "miniflux"; # Creates /run/miniflux.
        LoadCredential = "pg-password:/run/secrets/miniflux/pg-password";
        ExecStart = ''${miniflux-migrate}/bin/miniflux-migrate \
          ''${CREDENTIALS_DIRECTORY}/pg-password
        '';
      } // hardening;
    };

    systemd.services.minifluxng-create-admin = {
      description = "Miniflux create admin";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" "minifluxng-migrate.service" ];
      environment.DATABASE_URL = database-url;

      # TODO max runtime, if over then kill

      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        RuntimeDirectory = "miniflux"; # Creates /run/miniflux.
        LoadCredential = [
          "pg-password:/run/secrets/miniflux/pg-password"
          "admin-username:/run/secrets/miniflux/admin-username"
          "admin-password:/run/secrets/miniflux/admin-password"
        ];
        ExecStart = ''${miniflux-create-admin}/bin/miniflux-create-admin \
          ''${CREDENTIALS_DIRECTORY}/pg-password \
          ''${CREDENTIALS_DIRECTORY}/admin-username \
          ''${CREDENTIALS_DIRECTORY}/admin-password
        '';
      } // hardening;
    };

    systemd.services.minifluxng = {
      description = "Miniflux";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" "minifluxng-create-admin.service" ];
      environment = {
        DATABASE_URL = database-url;
        LISTEN_ADDR = cfg.listen-address;
        METRICS_COLLECTOR = if cfg.metrics-enable then "1" else "0";
        METRICS_ALLOWED_NETWORKS = cfg.metrics-allowed-networks;
      };

      # TODO automatic restart on failure

      serviceConfig = {
        Type = "simple";
        DynamicUser = true;
        RuntimeDirectory = "miniflux"; # Creates /run/miniflux.
        LoadCredential = "pg-password:/run/secrets/miniflux/pg-password";
        ExecStart = ''${miniflux}/bin/miniflux \
          ''${CREDENTIALS_DIRECTORY}/pg-password
        '';
      } // hardening;
    };

    systemd.services.minifluxng-reset-feed-erros = {
      description = "Miniflux reset feed errors";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" "minifluxng.service" ];

      environment = {
        DATABASE_URL = database-url;
        LISTEN_ADDR = cfg.listen-address;
        METRICS_COLLECTOR = if cfg.metrics-enable then "1" else "0";
        METRICS_ALLOWED_NETWORKS = cfg.metrics-allowed-networks;
      };

      startAt = "00/4:00"; # Every four hours.

      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        RuntimeDirectory = "miniflux"; # Creates /run/miniflux.
        LoadCredential = "pg-password:/run/secrets/miniflux/pg-password";
        ExecStart = ''${miniflux-reset-feed-errors}/bin/miniflux-reset-feed-errors \
          ''${CREDENTIALS_DIRECTORY}/pg-password
        '';
      } // hardening;
    };
  };
}
