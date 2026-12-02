{ ... }: {
  # atticd is a DynamicUser service, so its state lives under
  # /var/lib/private/atticd. Only server.db is backed up: it holds every
  # cache's signing keypair and config, which can't be regenerated without
  # re-keying trusted-public-keys on all hosts. storage/ (NAR chunks) is
  # deliberately excluded - it's a cache, repopulated by CI pushes.
  backups.restic.jobs.forge = {
    paths = [ "/var/lib/private/atticd/server.db" ];
    # Stop atticd so the SQLite DB is consistent on disk.
    stopServices = [ "atticd.service" ];
  };
}
