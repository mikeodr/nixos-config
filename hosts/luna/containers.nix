{ config, ... }:
let
  freshRSSDataDir = "/var/lib/freshrss";
in
{
  sops.secrets.mealie = {
    sopsFile = ./secrets.yaml;
    owner = config.users.users.specter.name;
    group = config.users.users.nobody.group;
    mode = "0440";
  };

  virtualisation = {
    docker.enable = true;
    oci-containers.backend = "docker";

    oci-containers.containers = {
      freshrss = {
        image = "freshrss/freshrss:latest";
        environment = {
          BASE_URL = "freshrss.unusedbytes.ca";
          TZ = "America/Toronto";
          CRON_MIN = "*/10";
        };
        ports = [
          "8080:80"
        ];
        volumes = [
          "${freshRSSDataDir}/data:/var/www/FreshRSS/data"
          "${freshRSSDataDir}/extensions:/var/www/FreshRSS/extensions"
        ];
      };

      mealie = {
        image = "ghcr.io/mealie-recipes/mealie:v3.31.0";
        autoStart = true;
        volumes = [ "/var/lib/pods/mealie/data:/app/data" ];
        environmentFiles = [
          config.sops.secrets.mealie.path
        ];
        environment = {
          TZ = "America/Toronto";
          PUID = "1000";
          PGID = "1000";
          ALLOW_SIGNUP = "false";
          DB_ENGINE = "sqlite";
          BASE_URL = "https://mealie.unusedbytes.ca";
          OIDC_AUTH_ENABLED = "true";
          OIDC_AUTO_REDIRECT = "false";
          OIDC_PROVIDER_NAME = "Tailscale";
          OIDC_NAME_CLAIM = "email";
          # tsidp does not emit the email_verified claim (required since v3.21.0)
          OIDC_REQUIRES_EMAIL_VERIFICATION = "false";
          # OIDC secrets expected in env file (config.sops.secrets.mealie.path):
          # OIDC_CLIENT_ID
          # OIDC_CLIENT_SECRET
          # OIDC_DISCOVERY_URL
        };
        ports = [ "9000:9000/tcp" ];
      };

      nzbget = {
        autoStart = true;
        image = "lscr.io/linuxserver/nzbget:latest";
        ports = [ "127.0.0.1:6789:6789" ];
        environment = {
          TZ = "America/Toronto";
          PUID = "1000";
          PGID = "100";
        };
        extraOptions = [ "--pull=always" ];
        volumes = [
          "/var/lib/nzbget:/config"
          "/data/downloads:/downloads"
        ];
      };

      sonarr = {
        autoStart = true;
        image = "lscr.io/linuxserver/sonarr:latest";
        ports = [ "127.0.0.1:8989:8989" ];
        environment = {
          TZ = "America/Toronto";
          PUID = "1000";
          PGID = "100";
        };
        extraOptions = [ "--pull=always" ];
        volumes = [
          "/var/lib/sonarr:/config"
          "/mnt/media/TV:/tv"
          "/data/downloads:/downloads"
        ];
      };

      radarr = {
        autoStart = true;
        image = "lscr.io/linuxserver/radarr:latest";
        ports = [ "127.0.0.1:7878:7878" ];
        environment = {
          TZ = "America/Toronto";
          PUID = "1000";
          PGID = "100";
        };
        extraOptions = [ "--pull=always" ];
        volumes = [
          "/var/lib/radarr:/config"
          "/mnt/media/Movies:/movies"
          "/data/downloads:/downloads"
        ];
      };

      prowlarr = {
        autoStart = true;
        image = "lscr.io/linuxserver/prowlarr:latest";
        ports = [ "127.0.0.1:9696:9696" ];
        environment = {
          TZ = "America/Toronto";
          PUID = "1000";
          PGID = "100";
        };
        extraOptions = [ "--pull=always" ];
        volumes = [
          "/var/lib/prowlarr:/config"
        ];
      };

      lidarr = {
        autoStart = true;
        image = "lscr.io/linuxserver/lidarr:latest";
        ports = [ "8686:8686" ];
        environment = {
          TZ = "America/Toronto";
          PUID = "1000";
          PGID = "100";
        };
        extraOptions = [ "--pull=always" ];
        volumes = [
          "/var/lib/lidarr:/config"
          "/mnt/music:/music"
          "/data/downloads:/downloads"
        ];
      };

      overseerr = {
        autoStart = true;
        image = "ghcr.io/seerr-team/seerr:latest";
        ports = [ "5055:5055" ];
        environment = {
          LOG_LEVEL = "info";
          TZ = "America/Toronto";
        };
        volumes = [
          "/var/lib/overseerr:/app/config"
        ];
      };

      stirlingpdf = {
        autoStart = true;
        image = "frooodle/s-pdf:latest";
        ports = [ "127.0.0.1:8082:8080" ];
        volumes = [
          "/var/stirlingpdf/trainingData:/usr/share/tessdata" # Required for extra OCR languages
          "/var/stirlingpdf/extraConfigs:/configs"
          "/var/stirlingpdf/customFiles:/customFiles/"
          "/var/stirlingpdf/logs:/logs/"
          "/var/stirlingpdf/pipeline:/pipeline/"
        ];
        environment = {
          LANGS = "en_CA";
        };
      };
    };
  };

  systemd.services =
    let
      # /mnt/media is an NFS automount: `docker run -v /mnt/media/...` accessing
      # its bind-mount source already triggers/blocks on the automount itself
      # (kernel autofs semantics - confirmed no RequiresMountsFor needed), and
      # a genuine mount failure makes `docker run` exit non-zero, a real
      # ExecStart failure that Restart=on-failure (set by the oci-containers
      # module) already catches. The only gap is the default restart budget
      # (5 tries/10s) being too small for a multi-second boot-time network
      # race, so widen it here.
      generousRestart = {
        startLimitIntervalSec = 300;
        startLimitBurst = 30;
        serviceConfig.RestartSec = "5s";
      };
    in
    {
      "docker-nzbget" = generousRestart;
      "docker-sonarr" = generousRestart;
      "docker-radarr" = generousRestart;
    };
}
