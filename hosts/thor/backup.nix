{ ... }: {
  backups.restic.jobs.thor = {
    paths = [ "/var/lib/plex/Plex Media Server" ];
    exclude = [
      "/var/lib/plex/Plex Media Server/Cache"
      "/var/lib/plex/Plex Media Server/Crash Reports"
    ];
    stopServices = [ "plex.service" ];
    noScan = true;
  };
}
