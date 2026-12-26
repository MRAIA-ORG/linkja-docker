# Linkja Docker Images

This project contains the necessary files to create Docker images for the linkja software suite.  This has helped ease deployment across platforms.  Even though linkja is built using Java (which is cross-platform), the underlying reliance on OpenSSL and a C crypto library can make cross-platform building difficult to maintain.  The use of Docker images and containers was implemented to address this.

The following sub-projects exist.  You can find instructions on building the Docker image, as well as instructions on running the Docker containers.

* [linkja-crypto](linkja-crypto)
* [linkja-hashing](linkja-hashing)
* [linkja-matching](linkja-matching)
* [linkja-salt-engine](linkja-salt-engine)

This repository also contains a [sample test data directory](test-data) that will get you up and going quickly for a simple test.

## Non-root execution and `/data` permissions

Images built from this change run as the non-root user `linkja` (UID `10001`, GID `10001`). Older published images on Docker Hub still run as `root`.
The application files in `/opt/linkja` stay owned by `root` with read and execute permissions, and `/data` is owned by `linkja:linkja`.

- **Linux host bind mounts:** pass `--user "$(id -u):$(id -g)"` on `docker run` so the container matches your host folder permissions (such as mode `0755` folders and mode `0600` private keys). For `linkja-crypto`, this flag needs an image made from this change.
- **Files from earlier root runs:** output files left in a host folder or existing named Docker volume by an earlier `root` container run stay owned by `root` and cannot be overwritten by a non-root container. For a host folder on Linux, run `sudo chown -R "$(id -u):$(id -g)" "$PWD"` only inside your project data folder. For an existing named Docker volume, repair ownership with a one-off root container (`docker run --rm -u 0 -v <volume>:/data alpine chown -R 10001:10001 /data`) or recreate the volume.
- **Checking the container user:** on a Docker-enabled host, run `docker run --rm --entrypoint id <image> -u` and confirm it prints `10001`. Live image builds for `linkja-hashing`, `linkja-matching`, and `linkja-salt-engine` depend on the pinned `MRAIA-ORG` release upgrade in `MRAIA-ORG/linkja-workspace#8`.
