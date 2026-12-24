# Droidmac fork changes

Droidmac is based on [Mac.apk](https://github.com/kksimp/Mac.apk). This fork
uses the Droidmac name, icon, and identifiers to distinguish its app and builds
from the official Mac.apk project, as described in upstream
[`TRADEMARKS.md`](https://github.com/kksimp/Mac.apk/blob/main/TRADEMARKS.md#the-macapk-name-and-logo).

The source for Droidmac is published at
[github.com/minhnt33/Droidmac](https://github.com/minhnt33/Droidmac) under the
GNU AGPL v3.0 (see [LICENSE](LICENSE)). Upstream notices and contributor terms
are retained.

## Rename map

| Upstream identifier or name | Droidmac identifier or name |
| --- | --- |
| `org.macapk.*` | `com.droidmac.*` |
| `org.macapk.launcher` | `com.droidmac.launcher` |
| `org.macapk.system` | `com.droidmac.system` |
| `Mac.apk` (app and user data paths) | `Droidmac` |
| `Mac.apk.app` | `Droidmac.app` |

## Fork changelog

- Renamed the app and its app-facing identifiers to distinguish this fork from
  the official Mac.apk project.
- Added a distinct app icon and updated fork-specific references and paths.
- Kept `LICENSE`, `THIRD_PARTY_NOTICES.txt`, `CLA.md`, and `TRADEMARKS.md`
  unchanged from upstream.
