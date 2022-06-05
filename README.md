# miniflux.nix - Opinionated Miniflux NixOS module

This Nix Flake provides a opinionated NixOS module for [Miniflux][miniflux]. I was unhappy with certain design decisions of the upstream NixOS module and therefore decided to build my own module.


The following features are provided:

* Secret management using [sops-nix](https://github.com/Mic92/sops-nix)
* Remote database support (upstream wants to run PostgreSQL locally)
* Stateless service using systemd `DynamicUser`
* Runs database migration as separate systemd unit upfront
* Runs admin user creation as separate systemd unit upfront
* Systemd hardening
* Reset feed errors periodically via systemd service
* OpenID Connect support
* Configurable Prometheus metrics support


## How to use this?

Database preparation (this needs to be done manually before applying the module), either like this:

        $ sudo -u postgres -i

        $ createuser -P miniflux
        Enter password for new role: ******
        Enter it again: ******

        $ createdb -O miniflux miniflux

        $ psql miniflux -c 'create extension hstore'


Or alternatively by using SQL:

        CREATE ROLE miniflux WITH LOGIN ENCRYPTED PASSWORD 'password';
        CREATE DATABASE miniflux OWNER miniflux;
        \connect miniflux
        CREATE EXTENSION hstore;


A sops secret is required with the following structure:

        miniflux:
            pg-password: database-password
            admin-username: your-admin-username
            admin-password: your-admin-password
            oidc-client-secret: your-OpenID-Connect-secret (Optional)


NixOS configuration:

        services.minifluxng = {
          enable = true;
          dbhost = "ip-or-hostname-of-DB-host";
          oidc-enable = true;
          oidc-client-id = "miniflux";
          oidc-redirect-url = "https://your-domain.tld/oauth2/oidc/callback";
          oidc-discovery-endpoint = "https://your-idp/prefix";
          oidc-user-creation = true;
          listen-address = "listen-ip:listen-port";
          metrics-enable = true;
          metrics-allowed-networks = "some-CIDR";
        };


## Contributions

Contributions are welcome as patches to the [mailing list](https://lists.sr.ht/~bwolf/public-inbox).


## License

[Apache License](./LICENSE)


[miniflux]: https://miniflux.app/
