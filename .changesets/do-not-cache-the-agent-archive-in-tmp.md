---
bump: patch
type: change
---

Do not cache the downloaded agent archive in the shared `/tmp` directory. The installer now keeps the archive in memory, and extracts the same data that passed the checksum verification. Before this change, another user on the same machine could replace the archive between the checksum verification and the extraction.

If you put the agent archive in `/tmp` yourself, for example for a build without network access, the installer no longer uses it. The installer must be able to download the archive, directly or through a proxy.
