# Build cache

Needs a Mac serving a private Swift package repository (homerun-service works well: its debug build
takes about 3 minutes). The workflow builds next to the checkout:

```yaml
jobs:
  build:
    runs-on: [self-hosted, homerun]
    steps:
      - uses: actions/checkout@v4
      - run: swift build --scratch-path ../.build
      - run: swift test --scratch-path ../.build
```

1. **First run.** Push. `homerun logs <runner>` (stderr of `homerun-vm`) shows `build cache: …/caches/default.ext4`,
   and after the job `the build cache is updated`. Environments shows the cache's size.
2. **Second run.** Change one source file and push. The build only compiles what changed; note the
   time next to the first run's.
3. **Stopped job.** Push and `homerun stop` while it builds. The log says `the build cache is left
   as it was`; the next run still builds incrementally from step 2's cache.
4. **Default branch only.** In Environments set "Updated by" to "Only pushes to the default branch".
   Open a pull request: its job log shows `Homerun: this job leaves the build cache as it was`, and
   the Mac's log says the cache is left as it was. A push to main updates it again.
5. **Two at once (32 GB Mac).** Push two repositories at the same time. Both start from the same
   cache; the one that ends last becomes the cache, neither job fails.
6. **Clear.** Clear cache in Environments: the size goes to Empty, the next job builds from scratch.
7. **Rebuild.** Build again in Environments: when the new image is ready the cache is empty.
8. **External volume.** In Settings, Build cache, choose a folder on an external APFS disk. The old
   cache in Application Support is gone; the next job makes `Homerun Cache/default.ext4` on the
   disk. Eject the disk and push: the job runs (log: `running without the build cache`). A folder
   on an exFAT disk is refused by the app.

## Results

| Date | Mac | Result |
|------|-----|--------|
